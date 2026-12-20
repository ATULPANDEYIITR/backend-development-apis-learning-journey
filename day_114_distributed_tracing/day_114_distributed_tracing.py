#!/usr/bin/env python3
"""
Day 114 - Distributed Tracing
Trace IDs, parent-child spans, service context propagation, and trace summaries.
Run: python day_114_distributed_tracing.py
"""
from dataclasses import dataclass, field
from typing import Dict, List, Optional
import uuid


@dataclass
class Span:
    trace_id: str
    span_id: str
    name: str
    service: str
    parent_span_id: Optional[str]
    start_ms: float
    end_ms: Optional[float] = None
    attributes: Dict[str, str] = field(default_factory=dict)

    @property
    def duration_ms(self) -> float:
        if self.end_ms is None:
            raise RuntimeError("Span has not ended.")
        return self.end_ms - self.start_ms


class Tracer:
    def __init__(self) -> None:
        self.trace_id = uuid.uuid4().hex
        self.spans: List[Span] = []

    def start_span(self, name: str, service: str, parent: Optional[Span],
                   start_ms: float, attributes: Optional[Dict[str, str]] = None) -> Span:
        span = Span(
            trace_id=self.trace_id,
            span_id=uuid.uuid4().hex[:16],
            name=name,
            service=service,
            parent_span_id=parent.span_id if parent else None,
            start_ms=start_ms,
            attributes=attributes or {},
        )
        self.spans.append(span)
        return span

    def finish(self, span: Span, end_ms: float) -> None:
        if end_ms < span.start_ms:
            raise ValueError("Span end cannot precede its start.")
        if span.end_ms is not None:
            raise RuntimeError("Span can only be finished once.")
        span.end_ms = end_ms

    def propagation_headers(self, span: Span) -> Dict[str, str]:
        # Simplified W3C traceparent shape: version-trace-id-parent-id-flags.
        return {"traceparent": f"00-{span.trace_id}-{span.span_id}-01"}

    def summary(self) -> None:
        for span in self.spans:
            parent = span.parent_span_id or "ROOT"
            print(f"{span.service:12} {span.name:22} parent={parent} "
                  f"duration={span.duration_ms:.1f}ms")


def main() -> None:
    tracer = Tracer()
    root = tracer.start_span("POST /orders", "api-gateway", None, 0.0)
    auth = tracer.start_span("validate-token", "identity", root, 2.0)
    tracer.finish(auth, 8.0)
    inventory = tracer.start_span("reserve-stock", "inventory", root, 10.0,
                                  {"sku": "SKU-1001"})
    tracer.finish(inventory, 38.0)
    persist = tracer.start_span("insert-order", "orders", root, 40.0)
    tracer.finish(persist, 55.0)
    tracer.finish(root, 60.0)

    print("Trace ID:", tracer.trace_id)
    print("Propagated context:", tracer.propagation_headers(root))
    print("\nTrace spans:")
    tracer.summary()


if __name__ == "__main__":
    main()
