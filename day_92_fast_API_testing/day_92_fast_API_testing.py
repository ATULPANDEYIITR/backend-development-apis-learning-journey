"""
FastAPI Testing: TestClient, Dependency Overrides, and Authentication Testing

Requirements:
    pip install fastapi httpx

Execution:
    python fastapi_testing.py

The script defines a FastAPI application and executes integration tests
using Starlette TestClient and Python unittest.
"""

from dataclasses import dataclass, field
from typing import Annotated, Protocol
from unittest import TestCase, main
from enum import Enum

from fastapi import (
    Depends,
    FastAPI,
    HTTPException,
    Header,
    status,
)
from fastapi.testclient import TestClient
from pydantic import BaseModel, Field


# ============================================================
# 1. DOMAIN MODELS
# ============================================================

class Role(str, Enum):
    USER = "user"
    ADMIN = "admin"


@dataclass(frozen=True)
class User:
    username: str
    role: Role


@dataclass
class Item:
    item_id: int
    name: str
    price: float


class ItemCreate(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    price: float = Field(gt=0, le=1_000_000)


class ItemResponse(BaseModel):
    item_id: int
    name: str
    price: float


# ============================================================
# 2. REPOSITORY INTERFACE AND IMPLEMENTATION
# ============================================================

class ItemRepository(Protocol):
    def get_all(self) -> list[Item]:
        ...

    def add(self, item: Item) -> Item:
        ...


@dataclass
class MemoryItemRepository:
    items: dict[int, Item] = field(default_factory=dict)
    next_id: int = 1

    def get_all(self) -> list[Item]:
        return list(self.items.values())

    def add(self, item: Item) -> Item:
        if item.item_id in self.items:
            raise ValueError("Duplicate item identifier")

        self.items[item.item_id] = item
        self.next_id = max(self.next_id, item.item_id + 1)
        return item

    def create(self, name: str, price: float) -> Item:
        item = Item(self.next_id, name, price)
        self.add(item)
        return item


# ============================================================
# 3. APPLICATION DEPENDENCIES
# ============================================================

repository = MemoryItemRepository()

app = FastAPI(
    title="FastAPI Testing Demonstration",
    version="1.0.0",
)


def get_repository() -> ItemRepository:
    return repository


# A demonstration token registry.
# Production systems should use signed tokens and secure storage.
TOKEN_REGISTRY = {
    "user-test-token": User("test_user", Role.USER),
    "admin-test-token": User("test_admin", Role.ADMIN),
}


def get_current_user(
    authorization: Annotated[str | None, Header()] = None,
) -> User:

    if not authorization:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication required",
            headers={"WWW-Authenticate": "Bearer"},
        )

    scheme, separator, token = authorization.partition(" ")

    if not separator or scheme.lower() != "bearer" or not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid authorization header",
            headers={"WWW-Authenticate": "Bearer"},
        )

    user = TOKEN_REGISTRY.get(token)

    if user is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid authentication token",
            headers={"WWW-Authenticate": "Bearer"},
        )

    return user


def require_admin(
    current_user: Annotated[User, Depends(get_current_user)],
) -> User:

    if current_user.role != Role.ADMIN:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Administrator access required",
        )

    return current_user


# ============================================================
# 4. FASTAPI ROUTES
# ============================================================

@app.get("/health")
def health_check():
    return {"status": "healthy"}


@app.get("/items", response_model=list[ItemResponse])
def list_items(
    repo: Annotated[ItemRepository, Depends(get_repository)],
    user: Annotated[User, Depends(get_current_user)],
):
    return repo.get_all()


@app.post(
    "/items",
    response_model=ItemResponse,
    status_code=status.HTTP_201_CREATED,
)
def create_item(
    data: ItemCreate,
    repo: Annotated[ItemRepository, Depends(get_repository)],
    user: Annotated[User, Depends(require_admin)],
):
    if not isinstance(repo, MemoryItemRepository):
        raise HTTPException(
            status_code=500,
            detail="Repository does not support creation",
        )

    return repo.create(data.name, data.price)


@app.get("/admin")
def admin_dashboard(
    user: Annotated[User, Depends(require_admin)],
):
    return {
        "message": "Administrator dashboard",
        "username": user.username,
    }


# ============================================================
# 5. TEST FIXTURES AND DEPENDENCY OVERRIDES
# ============================================================

class FastAPITestCase(TestCase):

    def setUp(self):
        self.test_repository = MemoryItemRepository()

        self.test_repository.create("Keyboard", 2500)
        self.test_repository.create("Monitor", 12000)

        def override_repository():
            return self.test_repository

        app.dependency_overrides[get_repository] = override_repository

        self.client = TestClient(app)

    def tearDown(self):
        self.client.close()

        # Critical: remove overrides to prevent test contamination.
        app.dependency_overrides.clear()


# ============================================================
# 6. BASIC ENDPOINT TESTING
# ============================================================

class TestHealthEndpoint(FastAPITestCase):

    def test_health_returns_success(self):
        response = self.client.get("/health")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json(),
            {"status": "healthy"},
        )

    def test_health_content_type(self):
        response = self.client.get("/health")

        self.assertIn(
            "application/json",
            response.headers["content-type"],
        )


# ============================================================
# 7. AUTHENTICATION TESTING
# ============================================================

class TestAuthentication(FastAPITestCase):

    def test_missing_token_returns_401(self):
        response = self.client.get("/items")

        self.assertEqual(response.status_code, 401)
        self.assertEqual(
            response.json()["detail"],
            "Authentication required",
        )

        self.assertEqual(
            response.headers["www-authenticate"],
            "Bearer",
        )

    def test_invalid_token_returns_401(self):
        response = self.client.get(
            "/items",
            headers={
                "Authorization": "Bearer invalid-token"
            },
        )

        self.assertEqual(response.status_code, 401)

    def test_malformed_authorization_returns_401(self):
        response = self.client.get(
            "/items",
            headers={
                "Authorization": "Basic invalid-token"
            },
        )

        self.assertEqual(response.status_code, 401)

    def test_valid_user_token(self):
        response = self.client.get(
            "/items",
            headers={
                "Authorization": "Bearer user-test-token"
            },
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.json()), 2)


# ============================================================
# 8. DEPENDENCY OVERRIDE FOR AUTHENTICATION
# ============================================================

class TestAuthenticationOverrides(FastAPITestCase):

    def test_override_authenticated_user(self):
        fake_user = User("mock_user", Role.USER)

        app.dependency_overrides[get_current_user] = (
            lambda: fake_user
        )

        response = self.client.get("/items")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.json()), 2)

    def test_override_admin_dependency(self):
        fake_admin = User("mock_admin", Role.ADMIN)

        app.dependency_overrides[require_admin] = (
            lambda: fake_admin
        )

        response = self.client.get("/admin")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json()["username"],
            "mock_admin",
        )

    def test_override_repository_and_authentication(self):
        fake_user = User("isolated_user", Role.USER)

        app.dependency_overrides[get_current_user] = (
            lambda: fake_user
        )

        app.dependency_overrides[get_repository] = (
            lambda: MemoryItemRepository()
        )

        response = self.client.get("/items")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), [])


# ============================================================
# 9. AUTHORIZATION AND ROLE TESTING
# ============================================================

class TestAuthorization(FastAPITestCase):

    def test_regular_user_cannot_access_admin(self):
        response = self.client.get(
            "/admin",
            headers={
                "Authorization": "Bearer user-test-token"
            },
        )

        self.assertEqual(response.status_code, 403)

    def test_admin_can_access_admin(self):
        response = self.client.get(
            "/admin",
            headers={
                "Authorization": "Bearer admin-test-token"
            },
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.json()["username"],
            "test_admin",
        )

    def test_regular_user_cannot_create_item(self):
        response = self.client.post(
            "/items",
            json={"name": "Mouse", "price": 500},
            headers={
                "Authorization": "Bearer user-test-token"
            },
        )

        self.assertEqual(response.status_code, 403)

    def test_admin_can_create_item(self):
        response = self.client.post(
            "/items",
            json={"name": "Mouse", "price": 500},
            headers={
                "Authorization": "Bearer admin-test-token"
            },
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["name"], "Mouse")
        self.assertEqual(response.json()["price"], 500)


# ============================================================
# 10. REQUEST VALIDATION TESTING
# ============================================================

class TestRequestValidation(FastAPITestCase):

    def setUp(self):
        super().setUp()

        self.admin_headers = {
            "Authorization": "Bearer admin-test-token"
        }

    def test_missing_item_name(self):
        response = self.client.post(
            "/items",
            json={"price": 500},
            headers=self.admin_headers,
        )

        self.assertEqual(response.status_code, 422)

    def test_invalid_price(self):
        response = self.client.post(
            "/items",
            json={"name": "Mouse", "price": -10},
            headers=self.admin_headers,
        )

        self.assertEqual(response.status_code, 422)

    def test_empty_name(self):
        response = self.client.post(
            "/items",
            json={"name": "", "price": 100},
            headers=self.admin_headers,
        )

        self.assertEqual(response.status_code, 422)

    def test_excessive_price(self):
        response = self.client.post(
            "/items",
            json={"name": "Mouse", "price": 2000000},
            headers=self.admin_headers,
        )

        self.assertEqual(response.status_code, 422)

    def test_invalid_json_structure(self):
        response = self.client.post(
            "/items",
            json={"name": "Mouse", "price": "not-a-number"},
            headers=self.admin_headers,
        )

        self.assertEqual(response.status_code, 422)


# ============================================================
# 11. STATE ISOLATION TESTING
# ============================================================

class TestIsolation(FastAPITestCase):

    def test_first_test_repository_is_isolated(self):
        self.assertEqual(
            len(self.test_repository.get_all()),
            2,
        )

    def test_new_repository_starts_independently(self):
        new_repository = MemoryItemRepository()

        self.assertEqual(new_repository.get_all(), [])

    def test_dependency_overrides_are_cleared(self):
        self.assertIn(
            get_repository,
            app.dependency_overrides,
        )

        app.dependency_overrides.clear()

        self.assertNotIn(
            get_repository,
            app.dependency_overrides,
        )


# ============================================================
# 12. RESPONSE CONTRACT TESTING
# ============================================================

class TestResponseContracts(FastAPITestCase):

    def test_item_response_schema(self):
        response = self.client.get(
            "/items",
            headers={
                "Authorization": "Bearer user-test-token"
            },
        )

        self.assertEqual(response.status_code, 200)

        item = response.json()[0]

        self.assertEqual(
            set(item.keys()),
            {"item_id", "name", "price"},
        )

        self.assertIsInstance(item["item_id"], int)
        self.assertIsInstance(item["name"], str)
        self.assertIsInstance(item["price"], (int, float))

    def test_unauthorized_request_does_not_expose_items(self):
        response = self.client.get("/items")

        self.assertEqual(response.status_code, 401)


# ============================================================
# 13. TEST RUNNER
# ============================================================

if __name__ == "__main__":
    print("=" * 65)
    print("FASTAPI TESTING")
    print("TestClient | Dependency Overrides | Authentication")
    print("=" * 65)

    main(verbosity=2)
