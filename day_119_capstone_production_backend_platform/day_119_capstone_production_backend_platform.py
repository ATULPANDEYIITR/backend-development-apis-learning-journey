#!/usr/bin/env python3
"""
Day 119 - Capstone: Production Backend Platform
An in-memory order platform demonstrating authorization, idempotency,
inventory reservation, an outbox, cache reads, and dependency health.
Run: python day_119_capstone_production_backend_platform.py
Standard library only; this is a domain simulation, not a network server.
"""
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Dict, List


@dataclass
class Product:
    sku: str
    name: str
    price_cents: int
    available_quantity: int


@dataclass
class Order:
    order_id: int
    customer_id: str
    sku: str
    quantity: int
    total_cents: int
    status: str


class OrderPlatform:
    def __init__(self) -> None:
        self.products: Dict[str, Product] = {
            "SKU-1001": Product("SKU-1001", "Mechanical Keyboard", 7500, 10)
        }
        self.orders: Dict[int, Order] = {}
        self.idempotency: Dict[str, int] = {}
        self.outbox: List[dict] = []
        self.cache: Dict[str, dict] = {}
        self.next_order_id = 1
        self.dependencies = {"database": True, "cache": True, "event_broker": True}

    def create_order(self, role: str, customer_id: str, sku: str,
                     quantity: int, idempotency_key: str) -> Order:
        if role not in {"customer", "admin"}:
            raise PermissionError("Role is not allowed to create orders.")
        if not customer_id or not idempotency_key:
            raise ValueError("Customer and idempotency key are required.")
        if quantity < 1 or quantity > 20:
            raise ValueError("Quantity must be between 1 and 20.")
        if idempotency_key in self.idempotency:
            return self.orders[self.idempotency[idempotency_key]]

        product = self.products.get(sku)
        if product is None:
            raise LookupError("Product does not exist.")
        if product.available_quantity < quantity:
            raise ValueError("Insufficient stock.")

        # This block represents one database transaction in a real service.
        product.available_quantity -= quantity
        order = Order(self.next_order_id, customer_id, sku, quantity,
                      product.price_cents * quantity, "PENDING_PAYMENT")
        self.orders[order.order_id] = order
        self.idempotency[idempotency_key] = order.order_id
        self.outbox.append({
            "event_id": f"order-created-{order.order_id}",
            "event_type": "order.created",
            "aggregate_id": order.order_id,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "published": False,
        })
        self.next_order_id += 1
        self.cache.pop("product:" + sku, None)
        return order

    def product_view(self, sku: str) -> dict:
        cache_key = "product:" + sku
        if self.dependencies["cache"] and cache_key in self.cache:
            return self.cache[cache_key]
        product = self.products[sku]
        view = {"sku": sku, "name": product.name,
                "price_cents": product.price_cents,
                "available_quantity": product.available_quantity}
        if self.dependencies["cache"]:
            self.cache[cache_key] = view
        return view

    def publish_outbox(self) -> int:
        if not self.dependencies["event_broker"]:
            raise ConnectionError("Event broker is unavailable; events remain pending.")
        published = 0
        for event in self.outbox:
            if not event["published"]:
                event["published"] = True
                published += 1
        return published

    def health(self) -> dict:
        return {
            "status": "healthy" if all(self.dependencies.values()) else "degraded",
            "dependencies": dict(self.dependencies),
            "pending_outbox_events": sum(not event["published"] for event in self.outbox),
        }


def main() -> None:
    platform = OrderPlatform()
    print("Product view:", platform.product_view("SKU-1001"))
    order = platform.create_order("customer", "customer-42", "SKU-1001", 2, "checkout-abc")
    replay = platform.create_order("customer", "customer-42", "SKU-1001", 2, "checkout-abc")
    print("\nCreated order:", order)
    print("Idempotent replay returns same order:", replay.order_id == order.order_id)
    print("Inventory after reservation:", platform.products["SKU-1001"].available_quantity)
    print("Outbox published:", platform.publish_outbox())
    print("Health:", platform.health())

    try:
        platform.create_order("guest", "guest-1", "SKU-1001", 1, "guest-key")
    except PermissionError as error:
        print("Expected authorization rejection:", error)


if __name__ == "__main__":
    main()
