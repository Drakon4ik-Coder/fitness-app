import logging
from typing import Any

from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from django.db import transaction
from django.db.models import Q
from django.utils import timezone
from drf_spectacular.utils import (
    OpenApiParameter,
    OpenApiResponse,
    OpenApiTypes,
    extend_schema,
)
from rest_framework.parsers import MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import PolicyConsentAccepted
from config.throttling import AtomicScopedRateThrottle
from foods import fatsecret
from foods.images import (
    MAX_IMAGE_BYTES,
    images_ok,
    safe_signature,
    validate_and_normalize_image,
)
from foods.models import FoodItem
from foods.serializers import (
    CustomFoodSerializer,
    FoodItemCheckResponseSerializer,
    FoodItemCheckSerializer,
    FoodItemCompactSerializer,
    FoodItemIngestSerializer,
    FoodItemSerializer,
)
from foods.typeahead import typeahead_match
from foods.upload_limits import MaxSizeUploadHandler

logger = logging.getLogger(__name__)


def _fatsecret_error_response(exc: Exception) -> Response:
    # Real upstream detail (partner error codes/messages, connection errors)
    # is already logged in foods.fatsecret — only a generic detail crosses
    # the client boundary here.
    if isinstance(exc, fatsecret.FatSecretNotConfigured):
        return Response(
            {"detail": "Food search partner is not configured."}, status=503
        )
    if isinstance(exc, fatsecret.FatSecretUpstreamError):
        if exc.status == 429:
            return Response(
                {"detail": "Food search partner is rate limited."}, status=429
            )
        return Response({"detail": "Food search partner error."}, status=502)
    raise exc


class FoodTypeaheadView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]

    @extend_schema(
        parameters=[
            OpenApiParameter(
                name="q",
                required=False,
                type=str,
                description=(
                    "Search query for name/brands. Three or more characters "
                    "match anywhere in the name or brand; shorter queries "
                    "match the start."
                ),
            ),
            OpenApiParameter(
                name="limit",
                required=False,
                type=int,
                description="Max number of items to return (1-50).",
            ),
        ],
        responses={
            200: FoodItemCompactSerializer(many=True),
            401: OpenApiResponse(description="Unauthorized"),
        },
    )
    def get(self, request: Request) -> Response:
        from django.db.models import Q

        query = request.query_params.get("q", "").strip()
        if not query:
            return Response([])

        limit_raw = request.query_params.get("limit")
        try:
            limit = int(limit_raw) if limit_raw is not None else 10
        except (TypeError, ValueError):
            limit = 10
        limit = max(1, min(limit, 50))

        items = (
            # Substring for 3+ characters, prefix below that (see
            # foods/typeahead.py): both served by an index.
            FoodItem.objects.filter(typeahead_match(query))
            # Global items plus the caller's own custom foods; other users'
            # customs stay private and soft-deleted foods stay gone.
            .filter(Q(owner__isnull=True) | Q(owner=request.user))
            .filter(deleted_at__isnull=True)
            # A global item the caller has overridden is replaced by their
            # override (which matches the owner filter above); everyone else
            # keeps seeing the global row.
            .exclude(
                overridden_by__owner_id=request.user.pk,
                overridden_by__deleted_at__isnull=True,
            )
            .order_by("name")
            .distinct()[:limit]
        )
        serializer = FoodItemCompactSerializer(
            items, many=True, context={"request": request}
        )
        return Response(serializer.data)


class FoodIngestView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]

    @extend_schema(
        request=FoodItemIngestSerializer,
        responses={
            200: FoodItemSerializer,
            400: OpenApiResponse(description="Invalid payload"),
            401: OpenApiResponse(description="Unauthorized"),
        },
    )
    def post(self, request: Request) -> Response:
        serializer = FoodItemIngestSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        item = serializer.save()
        output = FoodItemSerializer(item, context={"request": request})
        return Response(output.data)


class CustomFoodView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]

    @extend_schema(
        request=CustomFoodSerializer,
        responses={
            200: FoodItemSerializer,
            400: OpenApiResponse(description="Invalid payload"),
            401: OpenApiResponse(description="Unauthorized"),
        },
    )
    def post(self, request: Request) -> Response:
        serializer = CustomFoodSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        item = serializer.save(owner=request.user)
        output = FoodItemSerializer(item, context={"request": request})
        return Response(output.data)


class CustomFoodDetailView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]

    @extend_schema(
        responses={
            204: OpenApiResponse(description="Deleted"),
            401: OpenApiResponse(description="Unauthorized"),
            404: OpenApiResponse(description="Not found"),
        },
    )
    def delete(self, request: Request, food_item_id: int) -> Response:
        # Soft delete: the food disappears from search but logged meals keep
        # their history. 404 for missing AND not-owned alike, so existence of
        # other users' foods never leaks.
        item = FoodItem.objects.filter(
            pk=food_item_id,
            source=FoodItem.SOURCE_CUSTOM,
            owner_id=request.user.pk,
        ).first()
        if item is None:
            return Response({"detail": "Not found."}, status=404)
        if item.deleted_at is None:
            item.deleted_at = timezone.now()
            item.save(update_fields=["deleted_at"])
        return Response(status=204)


_NOT_FOUND_DETAIL = {"detail": "Not found."}
_IMAGE_TOO_BIG = "Image exceeds maximum allowed size."


def _find_uploadable_food(
    request: Request, food_item_id: int, *, lock: bool = False
) -> FoodItem | None:
    # Shared catalog rows (owner null) plus the caller's own live foods only.
    # Missing, foreign and soft-deleted ids all get the same 404 so sequential
    # ids can't be probed for existence.
    queryset = FoodItem.objects.select_for_update() if lock else FoodItem.objects
    return queryset.filter(
        Q(owner__isnull=True) | Q(owner=request.user),
        deleted_at__isnull=True,
        pk=food_item_id,
    ).first()


def _has_working_image(item: FoodItem) -> bool:
    # images_ok trusts the row; a file lost from the media volume (redeploy,
    # volume loss) still reads "ok" there. Treating that as working would turn
    # the protection/dedupe below into a permanent broken image, so an upload
    # stays the way to heal it.
    return images_ok(item) and default_storage.exists(item.image.name)


def _shared_image_protected(item: FoodItem) -> bool:
    # The shared catalog is visible to everyone and only promotion may change
    # shared data (KAN-154/KAN-32), so an upload can only give a shared food
    # its first image or repair a broken one.
    return item.owner_id is None and _has_working_image(item)


def _keeps_current_image(item: FoodItem, incoming_sig: str | None) -> bool:
    return _shared_image_protected(item) or (
        incoming_sig == item.image_signature and _has_working_image(item)
    )


def _discard_stored_image(name: str) -> None:
    # Storage is not transactional, so this cleanup runs after the DB outcome
    # it follows is already decided. Failing here must not replace that
    # outcome (the client's 200, or the original exception); the worst case is
    # an orphaned file, logged so it can be cleaned up.
    try:
        default_storage.delete(name)
    except Exception:
        logger.exception("Could not delete food image file %s", name)


class FoodImageUploadView(APIView):
    parser_classes = [MultiPartParser]
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]
    _size_guard: MaxSizeUploadHandler | None = None

    def initial(self, request: Request, *args: Any, **kwargs: Any) -> None:
        # Upload handlers can only be swapped before anything parses the body,
        # so this runs ahead of authentication and permissions: that stays
        # true even if a future auth class (session auth's CSRF check) reads
        # POST data.
        django_request = request._request
        self._size_guard = MaxSizeUploadHandler(django_request)
        django_request.upload_handlers = [
            self._size_guard,
            *django_request.upload_handlers,
        ]
        super().initial(request, *args, **kwargs)

    def _current_state(self, request: Request, item: FoodItem) -> Response:
        return Response(FoodItemSerializer(item, context={"request": request}).data)

    def _body_too_big(self, request: Request) -> bool:
        # The first body access: DRF parses the multipart stream here, through
        # the size guard. A cut-off body simply lacks the image, so the guard's
        # verdict has to win over "image is required".
        _ = request.data
        return self._size_guard is not None and self._size_guard.too_big

    def _read_signature(self, request: Request) -> str | None:
        incoming_sig = (request.data.get("image_signature") or "").strip() or None
        max_len = FoodItem._meta.get_field("image_signature").max_length
        if incoming_sig is not None and max_len is not None:
            if len(incoming_sig) > max_len:
                raise ValueError(
                    f"image_signature must be at most {max_len} characters."
                )
        return incoming_sig

    def _read_image(self, request: Request) -> bytes | None:
        image_file = request.FILES.get("image")
        if not image_file:
            return None
        # Before read(), so an oversize file is never pulled into memory
        # whichever handler stored it.
        if image_file.size is not None and image_file.size > MAX_IMAGE_BYTES:
            raise ValueError(_IMAGE_TOO_BIG)
        return validate_and_normalize_image(
            image_file.read(), image_file.content_type or ""
        )

    def _store_new_image(
        self, item: FoodItem, incoming_sig: str | None, image_bytes: bytes
    ) -> str:
        # Mirrors FieldFile.save without touching the row: the storage picks
        # a free name, so the file the row points at now is never overwritten,
        # and max_length trims long signatures to fit the column.
        field = item.image.field
        name = field.generate_filename(item, f"{safe_signature(incoming_sig)}.jpg")
        return default_storage.save(
            name, ContentFile(image_bytes), max_length=field.max_length
        )

    def _swap_in_image(
        self,
        request: Request,
        food_item_id: int,
        new_name: str,
        incoming_sig: str | None,
    ) -> tuple[FoodItem | None, bool]:
        # Returns the row's current state and whether it now references
        # new_name. The lock covers only this bookkeeping: the body was read
        # and decoded before it, so a slow client can't hold the row.
        with transaction.atomic():
            # Re-checked under the lock: since the unlocked check a concurrent
            # upload may have given a shared food its image (or stored the
            # same signature), or the food may have been deleted.
            item = _find_uploadable_food(request, food_item_id, lock=True)
            if item is None:
                return None, False
            # A row whose file was lost can point at the very name the storage
            # just handed back for our new file; that file is ours, not a
            # working image the row already had.
            if item.image.name != new_name and _keeps_current_image(item, incoming_sig):
                return item, False
            old_name = item.image.name if item.image else None
            item.image.name = new_name
            item.image_status = FoodItem.IMAGE_STATUS_OK
            item.image_downloaded_at = timezone.now()
            item.image_signature = incoming_sig
            item.save(
                update_fields=[
                    "image",
                    "image_status",
                    "image_downloaded_at",
                    "image_signature",
                ]
            )
            if old_name and old_name != new_name:
                # Only after commit: a rollback must leave the row pointing at
                # a file that still exists.
                transaction.on_commit(lambda: _discard_stored_image(old_name))
        return item, True

    @extend_schema(
        responses={
            200: FoodItemSerializer,
            400: OpenApiResponse(description="Invalid image data"),
            401: OpenApiResponse(description="Unauthorized"),
            404: OpenApiResponse(description="Food item not found"),
        },
    )
    def post(self, request: Request, food_item_id: int) -> Response:
        item = _find_uploadable_food(request, food_item_id)
        if item is None:
            return Response(_NOT_FOUND_DETAIL, status=404)
        # A 200 with the current state (not an error) because the mobile
        # upload is best-effort and an error would only add log noise.
        if _shared_image_protected(item):
            return self._current_state(request, item)
        if self._body_too_big(request):
            return Response({"detail": _IMAGE_TOO_BIG}, status=400)

        try:
            incoming_sig = self._read_signature(request)
            if _keeps_current_image(item, incoming_sig):
                return self._current_state(request, item)
            image_bytes = self._read_image(request)
        except ValueError as exc:
            return Response({"detail": str(exc)}, status=400)
        if image_bytes is None:
            return Response({"detail": "image is required."}, status=400)

        new_name = self._store_new_image(item, incoming_sig, image_bytes)
        try:
            current, applied = self._swap_in_image(
                request, food_item_id, new_name, incoming_sig
            )
        except Exception:
            _discard_stored_image(new_name)
            raise
        if not applied:
            _discard_stored_image(new_name)
        if current is None:
            return Response(_NOT_FOUND_DETAIL, status=404)
        return self._current_state(request, current)


class FoodCheckView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]

    @extend_schema(
        request=FoodItemCheckSerializer,
        responses={
            200: FoodItemCheckResponseSerializer,
            400: OpenApiResponse(description="Invalid payload"),
            401: OpenApiResponse(description="Unauthorized"),
        },
    )
    def post(self, request: Request) -> Response:
        serializer = FoodItemCheckSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        item = FoodItem.objects.filter(
            source=data["source"], external_id=data["external_id"]
        ).first()
        if item is None:
            return Response(
                {
                    "exists": False,
                    "up_to_date": False,
                    "food_item_id": None,
                    "images_ok": False,
                }
            )

        images_ok_value = images_ok(item)
        signature_matches = (item.image_signature or "") == (
            data.get("image_signature") or ""
        )
        hash_matches = (item.content_hash or "") == data["content_hash"]
        up_to_date = hash_matches and signature_matches and images_ok_value
        return Response(
            {
                "exists": True,
                "up_to_date": up_to_date,
                "food_item_id": item.id,
                "images_ok": images_ok_value,
            }
        )


class FatSecretSearchView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]
    # Shared "fatsecret" scope with FatSecretFoodView: every proxied call
    # spends the app-wide partner quota, so one account must be capped well
    # below the default user rate (see DEFAULT_THROTTLE_RATES) or it can
    # starve the shared budget and 429 every other user. The fixed window can
    # let one account spend up to twice its rate across a window boundary;
    # that's accepted: running out of quota is already handled (the partner's
    # 429 reaches the app as a rate-limit pause), and the 2x is bounded.
    throttle_classes = [AtomicScopedRateThrottle]
    throttle_scope = "fatsecret"

    @extend_schema(
        parameters=[
            OpenApiParameter(
                name="q",
                required=True,
                type=str,
                description="Search query (restaurant/menu item name).",
            ),
            OpenApiParameter(
                name="page",
                required=False,
                type=int,
                description="Zero-based page number (default 0).",
            ),
            OpenApiParameter(
                name="max_results",
                required=False,
                type=int,
                description="Max results per page, 1-50 (default 10).",
            ),
        ],
        responses={
            200: OpenApiResponse(
                response=OpenApiTypes.OBJECT,
                description="Verbatim FatSecret foods.search JSON passthrough.",
            ),
            400: OpenApiResponse(description="q is required"),
            401: OpenApiResponse(description="Unauthorized"),
            429: OpenApiResponse(description="Food search partner is rate limited"),
            502: OpenApiResponse(description="Food search partner error"),
            503: OpenApiResponse(description="Food search partner is not configured"),
        },
    )
    def get(self, request: Request) -> Response:
        q = request.query_params.get("q", "").strip()
        if not q:
            return Response({"detail": "q is required."}, status=400)

        page_raw = request.query_params.get("page")
        try:
            page = int(page_raw) if page_raw is not None else 0
        except (TypeError, ValueError):
            page = 0
        page = max(0, page)

        max_results_raw = request.query_params.get("max_results")
        try:
            max_results = int(max_results_raw) if max_results_raw is not None else 10
        except (TypeError, ValueError):
            max_results = 10
        max_results = max(1, min(max_results, 50))

        try:
            data = fatsecret.search_foods(q, page=page, max_results=max_results)
        except (
            fatsecret.FatSecretNotConfigured,
            fatsecret.FatSecretUpstreamError,
        ) as exc:
            return _fatsecret_error_response(exc)
        return Response(data)


class FatSecretFoodView(APIView):
    permission_classes = [IsAuthenticated, PolicyConsentAccepted]
    # Same shared "fatsecret" scope as FatSecretSearchView — one partner
    # budget, one bucket.
    throttle_classes = [AtomicScopedRateThrottle]
    throttle_scope = "fatsecret"

    @extend_schema(
        responses={
            200: OpenApiResponse(
                response=OpenApiTypes.OBJECT,
                description="Verbatim FatSecret food.get.v4 JSON passthrough.",
            ),
            400: OpenApiResponse(description="food_id must be numeric"),
            401: OpenApiResponse(description="Unauthorized"),
            429: OpenApiResponse(description="Food search partner is rate limited"),
            502: OpenApiResponse(description="Food search partner error"),
            503: OpenApiResponse(description="Food search partner is not configured"),
        },
    )
    def get(self, request: Request, food_id: str) -> Response:
        # isdigit() alone admits Unicode digits ("²", "١٢٣") that FatSecret
        # would reject — misclassifying client garbage as a 502 partner error
        # (and polluting the upstream-error logs). ASCII digits only.
        if not (food_id.isascii() and food_id.isdigit()):
            return Response({"detail": "food_id must be numeric."}, status=400)

        try:
            data = fatsecret.get_food(food_id)
        except (
            fatsecret.FatSecretNotConfigured,
            fatsecret.FatSecretUpstreamError,
        ) as exc:
            return _fatsecret_error_response(exc)
        return Response(data)
