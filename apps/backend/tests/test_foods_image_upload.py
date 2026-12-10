import io

import pytest
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.response import Response
from rest_framework.test import APIClient

from accounts.models import User
from foods.models import FoodItem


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
