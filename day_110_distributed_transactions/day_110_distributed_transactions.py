#!/usr/bin/env python3
"""
Day 110 - Distributed Transactions
Demonstrates a saga with reverse compensations and a two-phase commit model.
Run: python day_110_distributed_transactions.py

This is an in-memory teaching model. A production coordinator must persist
state, use idempotent commands, recover after process crashes, and reconcile
outcomes when a participant times out.
"""
from dataclasses import dataclass
from typing import Callable, List


@dataclass
class SagaStep:
    name: str
    action: Callable[[], None]
    compensate: Callable[[], None]


class Saga:
    def __init__(self, steps: List[SagaStep]) -> None:
        self.steps = steps
        self.completed: List[SagaStep] = []

    def execute(self, fail_at: str = "") -> bool:
        try:
            for step in self.steps:
                print("EXECUTE", step.name)
                if step.name == fail_at:
                    raise RuntimeError("Injected failure at " + step.name)
                step.action()
                self.completed.append(step)
            print("SAGA COMPLETED")
            return True
        except RuntimeError as error:
            print("SAGA FAILED:", error)
            for step in reversed(self.completed):
                print("COMPENSATE", step.name)
                step.compensate()
            print("SAGA COMPENSATION FINISHED")
            return False


@dataclass
class Participant:
    name: str
    can_prepare: bool = True
    state: str = "NEW"

    def prepare(self) -> bool:
        self.state = "PREPARED" if self.can_prepare else "VOTE_ABORT"
        return self.can_prepare

    def commit(self) -> None:
        if self.state != "PREPARED":
            raise RuntimeError(self.name + " is not prepared")
        self.state = "COMMITTED"

    def abort(self) -> None:
        if self.state in ("PREPARED", "VOTE_ABORT"):
            self.state = "ABORTED"


class TwoPhaseCommitCoordinator:
    def __init__(self, participants: List[Participant]) -> None:
        self.participants = participants

    def execute(self) -> bool:
        # Phase 1: ask every participant to prepare and vote.
        votes = [participant.prepare() for participant in self.participants]
        if not all(votes):
            # Phase 2 abort: no participant commits when any vote is negative.
            for participant in self.participants:
                participant.abort()
            decision = "ABORT"
        else:
            # Phase 2 commit: the coordinator issues the global decision.
            for participant in self.participants:
                participant.commit()
            decision = "COMMIT"
        print("2PC DECISION:", decision)
        for participant in self.participants:
            print(participant.name, participant.state)
        return decision == "COMMIT"


def main() -> None:
    saga = Saga([
        SagaStep("reserve_inventory", lambda: None, lambda: print("  release stock")),
        SagaStep("authorize_payment", lambda: None, lambda: print("  void authorization")),
        SagaStep("create_shipment", lambda: None, lambda: print("  cancel shipment")),
    ])
    print("SAGA FAILURE EXAMPLE")
    saga.execute(fail_at="create_shipment")

    print("\nTWO-PHASE COMMIT: ALL PARTICIPANTS VOTE YES")
    TwoPhaseCommitCoordinator([
        Participant("orders-db"), Participant("inventory-db"), Participant("ledger-db")
    ]).execute()

    print("\nTWO-PHASE COMMIT: INVENTORY VOTES NO")
    TwoPhaseCommitCoordinator([
        Participant("orders-db"), Participant("inventory-db", can_prepare=False),
        Participant("ledger-db")
    ]).execute()


if __name__ == "__main__":
    main()
