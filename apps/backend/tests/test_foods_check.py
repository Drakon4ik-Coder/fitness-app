import pytest
from django.contrib.auth import get_user_model
from django.core.files.base import ContentFile
from django.test import override_settings
from rest_framework.test import APIClient

from accounts.models import User
from foods.models import FoodItem


def _auth_client() -> APIClient:
    user = get_user_model().objects.create_user(
        email="checkuser@example.com",
        password="Str0ngPass!word",
        email_verified=True,
    )
    client = APIClient()
    token_response = client.post(
        "/api/v1/auth/token",
        {"email": user.email, "password": "Str0ngPass!word"},
        format="json",
    )
    access_token = token_response.data["access"]
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {access_token}")
    return client


@pytest.mark.django_db
@pytest.mark.integration
def test_foods_check_returns_up_to_date_when_images_ok(tmp_path) -> None:
    client = _auth_client()
    with override_settings(MEDIA_ROOT=tmp_path):
        item = FoodItem.objects.create(
            source=FoodItem.SOURCE_OPEN_FOOD_FACTS,
            external_id="123456789",
            barcode="123456789",
            name="Test Bar",
            brands="Test Brand",
            content_hash="hash-1",
            image_signature="front_en.1",
            image_status=FoodItem.IMAGE_STATUS_OK,
            raw_source_json={"product": {"product_name": "Test Bar"}},
        )
        item.image.save(
            "front_en.1.jpg",
            ContentFile(b"image"),
            save=False,
        )
        item.save()

        response = client.post(
            "/api/v1/foods/check",
            {
                "source": "openfoodfacts",
                "external_id": "123456789",
                "content_hash": "hash-1",
                "image_signature": "front_en.1",
            },
            format="json",
        )

    assert response.status_code == 200
    assert response.data["exists"] is True
    assert response.data["up_to_date"] is True
    assert response.data["images_ok"] is True
    assert response.data["food_item_id"] == item.id


@pytest.mark.django_db
@pytest.mark.integration
def test_foods_check_returns_not_up_to_date_when_images_missing() -> None:
    client = _auth_client()
    item = FoodItem.objects.create(
        source=FoodItem.SOURCE_OPEN_FOOD_FACTS,
        external_id="555",
        barcode="555",
        name="Test Missing",
        brands="Test Brand",
        content_hash="hash-2",
        image_signature="front_en.2",
        raw_source_json={"product": {"product_name": "Test Missing"}},
    )

    response = client.post(
        "/api/v1/foods/check",
        {
            "source": "openfoodfacts",
            "external_id": "555",
            "content_hash": "hash-2",
            "image_signature": "front_en.2",
        },
        format="json",
    )

    assert response.status_code == 200
    assert response.data["exists"] is True
    assert response.data["up_to_date"] is False
    assert response.data["images_ok"] is False
    assert response.data["food_item_id"] == item.id


def _check_client(email: str) -> tuple[APIClient, User]:
    user = User.objects.create_user(
        email=email, password="Str0ngPass!word", email_verified=True
    )
    client = APIClient()
    token = client.post(
        "/api/v1/auth/token",
        {"email": email, "password": "Str0ngPass!word"},
        format="json",
    )
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {token.data['access']}")
    return client, user


_NOT_FOUND = {
    "exists": False,
    "up_to_date": False,
    "food_item_id": None,
    "images_ok": False,
}


@pytest.mark.django_db
@pytest.mark.integration
def test_foods_check_rejects_custom_source() -> None:
    # KAN-150: /foods/check never accepts source=custom, so it can't turn a
    # custom external_id into another user's food id.
    client, owner = _check_client("check-custom-owner@example.com")
    FoodItem.objects.create(
        source=FoodItem.SOURCE_CUSTOM,
        external_id="custom-x",
        barcode=None,
        owner=owner,
        name="Private",
        raw_source_json={},
    )

    response = client.post(
        "/api/v1/foods/check",
        {"source": "custom", "external_id": "custom-x", "content_hash": "h"},
        format="json",
    )

    assert response.status_code == 400
    assert "food_item_id" not in response.data


@pytest.mark.django_db
@pytest.mark.integration
def test_foods_check_hides_another_users_owned_item() -> None:
    # KAN-150 defense in depth for /foods/check only: no API path creates an
    # owned row under a catalog source today (only the custom upsert sets
    # owner), but if one ever exists, check must not hand its id to others.
    alice, _ = _check_client("check-alice@example.com")
    bob, bob_user = _check_client("check-bob@example.com")
    item = FoodItem.objects.create(
        source=FoodItem.SOURCE_OPEN_FOOD_FACTS,
        external_id="owned-1",
        barcode=None,
        owner=bob_user,
        name="Bob's",
        content_hash="h",
        raw_source_json={},
    )
    payload = {
        "source": FoodItem.SOURCE_OPEN_FOOD_FACTS,
        "external_id": "owned-1",
        "content_hash": "h",
    }

    as_alice = alice.post("/api/v1/foods/check", payload, format="json")
    as_bob = bob.post("/api/v1/foods/check", payload, format="json")

    assert as_alice.status_code == 200
    assert as_alice.data == _NOT_FOUND
    assert as_bob.data["exists"] is True
    assert as_bob.data["food_item_id"] == item.id
