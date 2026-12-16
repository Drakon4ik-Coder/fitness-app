"""Owner-scoping of FoodItem lookups on meal entry creation (KAN-150)."""

import uuid
from datetime import timedelta
from decimal import Decimal
from types import SimpleNamespace

import pytest
from django.contrib.auth.models import AnonymousUser
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import User
from foods.models import FoodItem
from nutrition.models import MealEntry
from nutrition.serializers import MealEntryCreateSerializer

PASSWORD = "Str0ngPass!word"


def _client(email: str) -> tuple[APIClient, User]:
    user = User.objects.create_user(email=email, password=PASSWORD, email_verified=True)
    client = APIClient()
    token = client.post(
        "/api/v1/auth/token", {"email": email, "password": PASSWORD}, format="json"
    )
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {token.data['access']}")
    return client, user


def _global_food(external_id: str = "global-1") -> FoodItem:
    return FoodItem.objects.create(
        source=FoodItem.SOURCE_OPEN_FOOD_FACTS,
        external_id=external_id,
        barcode=external_id,
        name="Global Oats",
        kcal_100g=Decimal("380"),
        raw_source_json={},
    )


def _custom_food(
    owner: User,
    external_id: str,
    name: str = "Custom Granola",
    **extra: object,
) -> FoodItem:
    return FoodItem.objects.create(
        source=FoodItem.SOURCE_CUSTOM,
        external_id=external_id,
        barcode=None,
        owner=owner,
        name=name,
        kcal_100g=Decimal("450"),
        raw_source_json={},
        **extra,
    )


@pytest.mark.django_db
@pytest.mark.integration
def test_cannot_log_another_users_custom_food_and_no_existence_oracle() -> None:
    client_a, _ = _client("alice-scope@example.com")
    _, user_b = _client("bob-scope@example.com")
    bob_food = _custom_food(user_b, "bob-custom-1")
    missing_pk = bob_food.pk + 9999

    forbidden_resp = client_a.post(
        "/api/v1/nutrition/entries",
        {"food_item_id": bob_food.pk, "meal_type": "lunch", "quantity_g": "100"},
        format="json",
    )
    missing_resp = client_a.post(
        "/api/v1/nutrition/entries",
        {"food_item_id": missing_pk, "meal_type": "lunch", "quantity_g": "100"},
        format="json",
    )

    assert forbidden_resp.status_code == 400
    assert missing_resp.status_code == 400
    assert MealEntry.objects.count() == 0

    # Error body must match a truly non-existent pk modulo the pk number.
    assert (
        set(forbidden_resp.data.keys())
        == set(missing_resp.data.keys())
        == {"food_item_id"}
    )
    assert len(forbidden_resp.data["food_item_id"]) == 1
    assert len(missing_resp.data["food_item_id"]) == 1
    assert str(forbidden_resp.data["food_item_id"][0]).replace(
        str(bob_food.pk), "<pk>"
    ) == str(missing_resp.data["food_item_id"][0]).replace(str(missing_pk), "<pk>")


@pytest.mark.django_db
@pytest.mark.integration
def test_resurrect_rejects_another_users_custom_food_and_keeps_tombstone() -> None:
    client_a, user_a = _client("alice-resurrect@example.com")
    _, user_b = _client("bob-resurrect@example.com")
    global_food = _global_food("global-resurrect-1")
    bob_food = _custom_food(user_b, "bob-custom-resurrect-1")

    tombstone_time = timezone.now() - timedelta(minutes=5)
    entry = MealEntry.objects.create(
        user=user_a,
        food_item=global_food,
        meal_type=MealEntry.MEAL_LUNCH,
        consumed_at=tombstone_time,
        quantity_g=Decimal("100"),
        client_uuid=uuid.uuid4(),
        deleted_at=tombstone_time,
        updated_at=tombstone_time,
    )

    response = client_a.post(
        "/api/v1/nutrition/entries",
        {
            "food_item_id": bob_food.pk,
            "meal_type": "dinner",
            "quantity_g": "150",
            "client_uuid": str(entry.client_uuid),
            "client_updated_at": (tombstone_time + timedelta(minutes=1)).isoformat(),
        },
        format="json",
    )

    assert response.status_code == 400
    entry.refresh_from_db()
    assert entry.deleted_at is not None
    assert entry.food_item_id == global_food.pk


@pytest.mark.django_db
@pytest.mark.integration
def test_can_log_global_own_custom_and_own_soft_deleted_custom_food() -> None:
    client_a, user_a = _client("alice-allow@example.com")
    global_food = _global_food("global-allow-1")
    own_food = _custom_food(user_a, "alice-custom-1", name="Alice Oats")
    deleted_own_food = _custom_food(
        user_a,
        "alice-custom-deleted-1",
        name="Alice Archived Oats",
        deleted_at=timezone.now() - timedelta(days=1),
    )

    for food in (global_food, own_food, deleted_own_food):
        response = client_a.post(
            "/api/v1/nutrition/entries",
            {"food_item_id": food.pk, "meal_type": "breakfast", "quantity_g": "50"},
            format="json",
        )
        assert response.status_code == 201
        assert response.data["food_item"]["id"] == food.pk

    assert MealEntry.objects.filter(user=user_a).count() == 3


@pytest.mark.django_db
@pytest.mark.integration
def test_serializer_fails_closed_without_authenticated_request() -> None:
    _, user_b = _client("bob-closed@example.com")
    global_food = _global_food("global-closed-1")
    bob_food = _custom_food(user_b, "bob-closed-1")

    no_context = MealEntryCreateSerializer(
        data={"food_item_id": bob_food.pk, "meal_type": "lunch", "quantity_g": "100"}
    )
    assert not no_context.is_valid()
    assert "food_item_id" in no_context.errors

    anon_context = MealEntryCreateSerializer(
        data={"food_item_id": bob_food.pk, "meal_type": "lunch", "quantity_g": "100"},
        context={"request": SimpleNamespace(user=AnonymousUser())},
    )
    assert not anon_context.is_valid()
    assert "food_item_id" in anon_context.errors

    global_only = MealEntryCreateSerializer(
        data={"food_item_id": global_food.pk, "meal_type": "lunch", "quantity_g": "100"}
    )
    assert global_only.is_valid()
