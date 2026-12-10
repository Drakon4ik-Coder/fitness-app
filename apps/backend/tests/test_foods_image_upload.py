import io
from pathlib import Path
from typing import Any

import pytest
from django.core.files.storage import default_storage
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.files.uploadhandler import StopUpload, TemporaryFileUploadHandler
from django.test import override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.response import Response
from rest_framework.test import APIClient

from accounts.models import User
from foods import views as food_views
from foods.images import MAX_IMAGE_BYTES
from foods.models import FoodItem
from foods.upload_limits import MULTIPART_OVERHEAD_BYTES, MaxSizeUploadHandler


def _make_jpeg(size: tuple[int, int] = (1, 1)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color=(255, 0, 0)).save(buf, format="JPEG")
    return buf.getvalue()


def _auth_user_client(
    email: str = "uploaduser@example.com",
) -> tuple[User, APIClient]:
    user = User.objects.create_user(
        email=email,
        password="Str0ngPass!word",
        email_verified=True,
    )
    client = APIClient()
    token_response = client.post(
        "/api/v1/auth/token",
        {"email": email, "password": "Str0ngPass!word"},
        format="json",
    )
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {token_response.data['access']}")
    return user, client


def _auth_client() -> APIClient:
    return _auth_user_client()[1]


def _create_food_item() -> FoodItem:
    return FoodItem.objects.create(
        source=FoodItem.SOURCE_OPEN_FOOD_FACTS,
        external_id="upload-test-001",
        barcode="upload-test-001",
        name="Upload Test Bar",
        brands="Test Brand",
        raw_source_json={"product": {}},
    )


def _create_custom_food(
    owner: User, external_id: str = "custom-upload-001"
) -> FoodItem:
    return FoodItem.objects.create(
        source=FoodItem.SOURCE_CUSTOM,
        external_id=external_id,
        barcode=None,
        name=f"Private Food {external_id}",
        raw_source_json={},
        owner=owner,
    )


def _upload(
    client: APIClient, item_id: int, signature: str | None = "front_en.1"
) -> Response:
    data: dict[str, object] = {
        "image": SimpleUploadedFile(
            "image.jpg", _make_jpeg(), content_type="image/jpeg"
        ),
    }
    if signature is not None:
        data["image_signature"] = signature
    return client.post(f"/api/v1/foods/{item_id}/images", data, format="multipart")


def _upload_bytes(
    client: APIClient, item_id: int, payload: bytes, **extra: Any
) -> Response:
    return client.post(
        f"/api/v1/foods/{item_id}/images",
        {
            "image": SimpleUploadedFile(
                "image.jpg", payload, content_type="image/jpeg"
            ),
            "image_signature": "front_en.1",
        },
        format="multipart",
        **extra,
    )


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_valid_image(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()
    jpeg = _make_jpeg()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", jpeg, content_type="image/jpeg"
                ),
                "image_signature": "front_en.1",
            },
            format="multipart",
        )

    assert response.status_code == 200
    assert response.data["images_ok"] is True
    item.refresh_from_db()
    assert item.image_status == FoodItem.IMAGE_STATUS_OK
    assert item.image.name
    assert item.image_signature == "front_en.1"


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_dedup_same_signature(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()
    jpeg = _make_jpeg()

    with override_settings(MEDIA_ROOT=tmp_path):
        client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", jpeg, content_type="image/jpeg"
                ),
                "image_signature": "front_en.1",
            },
            format="multipart",
        )
        item.refresh_from_db()
        first_image_name = item.image.name

        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", jpeg, content_type="image/jpeg"
                ),
                "image_signature": "front_en.1",
            },
            format="multipart",
        )

    assert response.status_code == 200
    item.refresh_from_db()
    assert item.image.name == first_image_name


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_refreshes_on_new_signature(tmp_path) -> None:
    # The refresh path is owner-only: shared foods with a working image are
    # protected (see test_upload_shared_food_ok_image_not_overwritten).
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        first_image_name = item.image.name

        response = _upload(client, item.pk, "front_en.2")

    assert response.status_code == 200
    item.refresh_from_db()
    assert item.image.name != first_image_name
    assert item.image_signature == "front_en.2"
    assert item.image_status == FoodItem.IMAGE_STATUS_OK


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_own_food_dedup_same_signature(tmp_path) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        first_image_name = item.image.name
        first_downloaded_at = item.image_downloaded_at

        response = _upload(client, item.pk, "front_en.1")

    assert response.status_code == 200
    item.refresh_from_db()
    assert item.image.name == first_image_name
    assert item.image_downloaded_at == first_downloaded_at


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_shared_food_ok_image_not_overwritten(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        first_image_name = item.image.name
        first_downloaded_at = item.image_downloaded_at

        response = _upload(client, item.pk, "front_en.2")

    assert response.status_code == 200
    assert response.data["id"] == item.pk
    assert response.data["images_ok"] is True
    item.refresh_from_db()
    assert item.image.name == first_image_name
    assert item.image_signature == "front_en.1"
    assert item.image_downloaded_at == first_downloaded_at
    assert item.image_status == FoodItem.IMAGE_STATUS_OK


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_shared_food_failed_image_is_repaired(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        FoodItem.objects.filter(pk=item.pk).update(
            image_status=FoodItem.IMAGE_STATUS_FAILED
        )
        item.refresh_from_db()
        first_image_name = item.image.name

        response = _upload(client, item.pk, "front_en.2")

    assert response.status_code == 200
    assert response.data["images_ok"] is True
    item.refresh_from_db()
    assert item.image_status == FoodItem.IMAGE_STATUS_OK
    assert item.image_signature == "front_en.2"
    assert item.image.name != first_image_name


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_to_other_users_food_is_not_found(tmp_path) -> None:
    owner, owner_client = _auth_user_client("owner@example.com")
    _, attacker_client = _auth_user_client("attacker@example.com")
    item = _create_custom_food(owner)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(owner_client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        before = (
            item.image.name,
            item.image_signature,
            item.image_status,
            item.image_downloaded_at,
        )

        response = _upload(attacker_client, item.pk, "front_en.2")

    assert response.status_code == 404
    assert response.data == {"detail": "Not found."}
    assert item.name.encode() not in response.content
    item.refresh_from_db()
    assert (
        item.image.name,
        item.image_signature,
        item.image_status,
        item.image_downloaded_at,
    ) == before


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_to_soft_deleted_own_food_is_not_found(tmp_path) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)
    item.deleted_at = timezone.now()
    item.save(update_fields=["deleted_at"])

    with override_settings(MEDIA_ROOT=tmp_path):
        response = _upload(client, item.pk)

    assert response.status_code == 404
    assert response.data == {"detail": "Not found."}
    item.refresh_from_db()
    assert not item.image
    assert item.image_signature is None
    assert item.image_status == FoodItem.IMAGE_STATUS_NONE


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_oversize_rejected(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()
    oversize = b"x" * (5 * 1024 * 1024 + 1)

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", oversize, content_type="image/jpeg"
                ),
            },
            format="multipart",
        )

    assert response.status_code == 400
    assert "size" in response.data["detail"].lower()


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_oversize_signature_rejected(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()
    jpeg = _make_jpeg()
    max_len = FoodItem._meta.get_field("image_signature").max_length
    assert max_len is not None
    oversize_sig = "a" * (max_len + 1)

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", jpeg, content_type="image/jpeg"
                ),
                "image_signature": oversize_sig,
            },
            format="multipart",
        )

    # Oversized signature is a client error, not an unhandled 500 from the DB.
    assert response.status_code == 400
    assert "image_signature" in response.data["detail"]
    item.refresh_from_db()
    assert item.image_signature is None  # nothing persisted


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_wrong_content_type_rejected(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.txt", b"hello", content_type="text/plain"
                ),
            },
            format="multipart",
        )

    assert response.status_code == 400
    assert "content type" in response.data["detail"].lower()


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_invalid_image_bytes_rejected(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "fake.jpg", b"not-an-image", content_type="image/jpeg"
                ),
            },
            format="multipart",
        )

    assert response.status_code == 400
    assert "valid image" in response.data["detail"].lower()


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_unauthenticated_rejected(tmp_path) -> None:
    item = _create_food_item()
    client = APIClient()
    jpeg = _make_jpeg()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", jpeg, content_type="image/jpeg"
                ),
            },
            format="multipart",
        )

    assert response.status_code == 401


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_missing_file_rejected(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {"image_signature": "front_en.1"},
            format="multipart",
        )

    assert response.status_code == 400


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_not_found(tmp_path) -> None:
    client = _auth_client()

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            "/api/v1/foods/99999/images",
            {},
            format="multipart",
        )

    assert response.status_code == 404
    assert response.data == {"detail": "Not found."}


def _stored_files(root: Path) -> set[str]:
    return {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}


@pytest.mark.django_db
@pytest.mark.integration
@pytest.mark.parametrize(
    "size",
    [
        # Refused from the declared Content-Length, before any byte is read.
        6 * 1024 * 1024,
        # Inside the multipart allowance, so only the streaming count stops it.
        MAX_IMAGE_BYTES + 32 * 1024,
    ],
)
def test_upload_body_over_cap_is_cut_off_while_streaming(
    tmp_path, monkeypatch, size: int
) -> None:
    client = _auth_client()
    item = _create_food_item()
    oversize = b"x" * size
    # The default handler after the size guard is what writes temp files, so
    # what it is handed is what reached disk.
    reached_disk: list[int] = []
    real_receive = TemporaryFileUploadHandler.receive_data_chunk

    def counting_receive(self, raw_data, start):
        reached_disk.append(len(raw_data))
        return real_receive(self, raw_data, start)

    monkeypatch.setattr(
        TemporaryFileUploadHandler, "receive_data_chunk", counting_receive
    )

    with override_settings(MEDIA_ROOT=tmp_path):
        response = _upload_bytes(client, item.pk, oversize)

    assert response.status_code == 400
    assert response.data == {"detail": "Image exceeds maximum allowed size."}
    assert sum(reached_disk) <= MAX_IMAGE_BYTES
    assert _stored_files(tmp_path) == set()
    item.refresh_from_db()
    assert not item.image
    assert item.image_status == FoodItem.IMAGE_STATUS_NONE


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_declared_length_over_cap_rejected_unread(tmp_path) -> None:
    client = _auth_client()
    item = _create_food_item()
    declared = MAX_IMAGE_BYTES + MULTIPART_OVERHEAD_BYTES + 1

    with override_settings(MEDIA_ROOT=tmp_path):
        # The real body is a small valid image: the declared length alone has
        # to trigger the refusal (and the test payload would assert if the
        # parser tried to read the claimed bytes).
        response = _upload_bytes(
            client, item.pk, _make_jpeg(), CONTENT_LENGTH=str(declared)
        )

    assert response.status_code == 400
    assert response.data == {"detail": "Image exceeds maximum allowed size."}
    assert _stored_files(tmp_path) == set()
    item.refresh_from_db()
    assert not item.image


def test_size_guard_counts_across_file_parts() -> None:
    guard = MaxSizeUploadHandler()
    half = b"x" * (MAX_IMAGE_BYTES // 2)

    assert guard.receive_data_chunk(half, 0) == half
    guard.new_file("other", "b.jpg", "image/jpeg", None)
    assert guard.receive_data_chunk(half, 0) == half
    with pytest.raises(StopUpload):
        guard.receive_data_chunk(b"xx", len(half))
    assert guard.too_big is True


def test_size_guard_passes_declared_length_within_cap() -> None:
    guard = MaxSizeUploadHandler()

    result = guard.handle_raw_input(
        io.BytesIO(), {}, MAX_IMAGE_BYTES + MULTIPART_OVERHEAD_BYTES, "b"
    )

    assert result is None
    assert guard.too_big is False


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_replacement_deletes_old_file_only_after_commit(
    tmp_path, django_capture_on_commit_callbacks
) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        old_name = item.image.name

        with django_capture_on_commit_callbacks(execute=False) as callbacks:
            response = _upload(client, item.pk, "front_en.2")

        assert response.status_code == 200
        item.refresh_from_db()
        new_name = item.image.name
        assert new_name != old_name
        assert default_storage.exists(new_name)
        assert default_storage.exists(old_name)

        for callback in callbacks:
            callback()

        assert not default_storage.exists(old_name)
        assert default_storage.exists(new_name)
    assert item.image_signature == "front_en.2"


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_same_name_replacement_keeps_both_files_until_commit(
    tmp_path, django_capture_on_commit_callbacks
) -> None:
    # A repair re-sending the same signature maps to the same base name; the
    # storage must pick a fresh one instead of overwriting the current file.
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        FoodItem.objects.filter(pk=item.pk).update(
            image_status=FoodItem.IMAGE_STATUS_FAILED
        )
        item.refresh_from_db()
        old_name = item.image.name

        with django_capture_on_commit_callbacks(execute=False) as callbacks:
            response = _upload(client, item.pk, "front_en.1")

        assert response.status_code == 200
        item.refresh_from_db()
        new_name = item.image.name
        assert new_name != old_name
        assert default_storage.exists(new_name)
        assert default_storage.exists(old_name)

        for callback in callbacks:
            callback()

        assert default_storage.exists(new_name)
        assert not default_storage.exists(old_name)
    assert item.image_status == FoodItem.IMAGE_STATUS_OK


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_failed_db_update_keeps_old_file_and_removes_new(
    tmp_path, monkeypatch, django_capture_on_commit_callbacks
) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        old_name = item.image.name
        files_before = _stored_files(tmp_path)

        def failing_save(self, *args, **kwargs):
            raise RuntimeError("db down")

        monkeypatch.setattr(FoodItem, "save", failing_save)
        client.raise_request_exception = False
        with django_capture_on_commit_callbacks(execute=True) as callbacks:
            response = _upload(client, item.pk, "front_en.2")

        assert response.status_code == 500
        assert callbacks == []
        assert default_storage.exists(old_name)
        assert _stored_files(tmp_path) == files_before

    item.refresh_from_db()
    assert item.image.name == old_name
    assert item.image_signature == "front_en.1"


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_shared_food_gaining_image_meanwhile_is_not_overwritten(
    tmp_path, monkeypatch
) -> None:
    client = _auth_client()
    item = _create_food_item()
    other_name = "foods/uploadtest001/other.jpg"
    real_validate = food_views.validate_and_normalize_image

    def validate_while_other_upload_lands(raw: bytes, declared_ct: str) -> bytes:
        # Another request finishes between the unlocked check and the locked
        # re-check.
        FoodItem.objects.filter(pk=item.pk).update(
            image=other_name,
            image_status=FoodItem.IMAGE_STATUS_OK,
            image_signature="other",
        )
        return real_validate(raw, declared_ct)

    monkeypatch.setattr(
        food_views, "validate_and_normalize_image", validate_while_other_upload_lands
    )

    with override_settings(MEDIA_ROOT=tmp_path):
        default_storage.save(other_name, io.BytesIO(_make_jpeg()))
        response = _upload(client, item.pk, "front_en.1")

    assert response.status_code == 200
    assert response.data["images_ok"] is True
    item.refresh_from_db()
    assert item.image.name == other_name
    assert item.image_signature == "other"
    assert _stored_files(tmp_path) == {other_name}


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_food_deleted_meanwhile_is_not_found(tmp_path, monkeypatch) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)
    real_validate = food_views.validate_and_normalize_image

    def validate_while_food_is_deleted(raw: bytes, declared_ct: str) -> bytes:
        FoodItem.objects.filter(pk=item.pk).update(deleted_at=timezone.now())
        return real_validate(raw, declared_ct)

    monkeypatch.setattr(
        food_views, "validate_and_normalize_image", validate_while_food_is_deleted
    )

    with override_settings(MEDIA_ROOT=tmp_path):
        response = _upload(client, item.pk, "front_en.1")

    assert response.status_code == 404
    assert response.data == {"detail": "Not found."}
    assert _stored_files(tmp_path) == set()
    item.refresh_from_db()
    assert not item.image


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_long_signature_fits_image_column(tmp_path) -> None:
    user, client = _auth_user_client()
    item = _create_custom_food(user)
    max_sig_len = FoodItem._meta.get_field("image_signature").max_length
    assert max_sig_len is not None

    with override_settings(MEDIA_ROOT=tmp_path):
        response = _upload(client, item.pk, "s" * max_sig_len)

    assert response.status_code == 200
    item.refresh_from_db()
    image_max_len = FoodItem._meta.get_field("image").max_length
    assert image_max_len is not None
    assert len(item.image.name) <= image_max_len


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_signature_sent_as_file_part_is_rejected(tmp_path) -> None:
    # DRF merges multipart files into request.data, so a file part named
    # image_signature must be a 400, not an AttributeError 500.
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        response = client.post(
            f"/api/v1/foods/{item.pk}/images",
            {
                "image": SimpleUploadedFile(
                    "image.jpg", _make_jpeg(), content_type="image/jpeg"
                ),
                "image_signature": SimpleUploadedFile(
                    "sig.txt", b"front_en.1", content_type="text/plain"
                ),
            },
            format="multipart",
        )

    assert response.status_code == 400
    assert _stored_files(tmp_path) == set()
    item.refresh_from_db()
    assert not item.image


@pytest.mark.django_db
@pytest.mark.integration
def test_upload_never_reuses_a_name_pending_deletion(
    tmp_path, django_capture_on_commit_callbacks
) -> None:
    # The row's file went missing (volume loss), so its name is free again.
    # Upload A replaces it and schedules that name for deletion on commit; if
    # upload B were stored under the same freed name, A's callback would
    # delete B's live file.
    user, client = _auth_user_client()
    item = _create_custom_food(user)

    with override_settings(MEDIA_ROOT=tmp_path):
        assert _upload(client, item.pk, "front_en.1").status_code == 200
        item.refresh_from_db()
        default_storage.delete(item.image.name)

        with django_capture_on_commit_callbacks(execute=False) as upload_a:
            assert _upload(client, item.pk, "front_en.2").status_code == 200
        assert _upload(client, item.pk, "front_en.1").status_code == 200

        for callback in upload_a:
            callback()

        item.refresh_from_db()
        assert item.image_signature == "front_en.1"
        assert default_storage.exists(item.image.name)
