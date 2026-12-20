/*
 Day 110 - Distributed Transactions
 PostgreSQL saga journal and two-phase commit participant model.
 This schema records workflow state; it does not provide a distributed transaction manager.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS transaction_lab;

CREATE TABLE IF NOT EXISTS transaction_lab.distributed_workflows (
    workflow_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    business_key VARCHAR(120) NOT NULL UNIQUE,
    pattern VARCHAR(12) NOT NULL CHECK (pattern IN ('saga', 'two_phase')),
    status VARCHAR(20) NOT NULL DEFAULT 'started'
        CHECK (status IN ('started', 'running', 'committed', 'compensating', 'compensated', 'aborted', 'failed')),
    failure_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS transaction_lab.saga_steps (
    step_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    workflow_id UUID NOT NULL REFERENCES transaction_lab.distributed_workflows(workflow_id) ON DELETE CASCADE,
    step_number INTEGER NOT NULL CHECK (step_number > 0),
    step_name VARCHAR(100) NOT NULL,
    forward_command JSONB NOT NULL DEFAULT '{}'::jsonb,
    compensation_command JSONB NOT NULL DEFAULT '{}'::jsonb,
    status VARCHAR(20) NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'executing', 'completed', 'failed', 'compensating', 'compensated')),
    idempotency_key VARCHAR(160) NOT NULL,
    completed_at TIMESTAMPTZ,
    UNIQUE (workflow_id, step_number),
    UNIQUE (idempotency_key)
);

CREATE TABLE IF NOT EXISTS transaction_lab.participant_votes (
    workflow_id UUID NOT NULL REFERENCES transaction_lab.distributed_workflows(workflow_id) ON DELETE CASCADE,
    participant_name VARCHAR(100) NOT NULL,
    vote VARCHAR(20) NOT NULL CHECK (vote IN ('waiting', 'prepared', 'abort')),
    final_state VARCHAR(20) NOT NULL DEFAULT 'undecided'
        CHECK (final_state IN ('undecided', 'committed', 'aborted')),
    voted_at TIMESTAMPTZ,
    PRIMARY KEY (workflow_id, participant_name)
);

INSERT INTO transaction_lab.distributed_workflows (business_key, pattern, status)
VALUES ('order-2026-001', 'saga', 'compensating'),
       ('order-2026-002', 'two_phase', 'running')
ON CONFLICT (business_key) DO NOTHING;

INSERT INTO transaction_lab.saga_steps
    (workflow_id, step_number, step_name, forward_command, compensation_command, status, idempotency_key)
SELECT w.workflow_id, item.step_number, item.step_name, item.forward_command,
       item.compensation_command, item.status, item.idempotency_key
FROM transaction_lab.distributed_workflows w
CROSS JOIN (VALUES
    (1, 'reserve_inventory', '{"action":"reserve","sku":"SKU-1"}'::jsonb,
        '{"action":"release","sku":"SKU-1"}'::jsonb, 'completed', 'order-2026-001-step-1'),
    (2, 'authorize_payment', '{"action":"authorize","amount":1250}'::jsonb,
        '{"action":"void_authorization"}'::jsonb, 'completed', 'order-2026-001-step-2'),
    (3, 'create_shipment', '{"action":"create_shipment"}'::jsonb,
        '{"action":"cancel_shipment"}'::jsonb, 'failed', 'order-2026-001-step-3')
) AS item(step_number, step_name, forward_command, compensation_command, status, idempotency_key)
WHERE w.business_key = 'order-2026-001'
ON CONFLICT (workflow_id, step_number) DO NOTHING;

INSERT INTO transaction_lab.participant_votes (workflow_id, participant_name, vote)
SELECT w.workflow_id, participant.name, participant.vote
FROM transaction_lab.distributed_workflows w
CROSS JOIN (VALUES ('orders-db', 'prepared'), ('inventory-db', 'prepared'),
                   ('ledger-db', 'waiting')) AS participant(name, vote)
WHERE w.business_key = 'order-2026-002'
ON CONFLICT (workflow_id, participant_name) DO NOTHING;

-- Review saga progress and the commands required for compensation.
SELECT w.business_key, w.status AS workflow_status, s.step_number, s.step_name,
       s.status AS step_status, s.compensation_command
FROM transaction_lab.distributed_workflows w
JOIN transaction_lab.saga_steps s USING (workflow_id)
WHERE w.pattern = 'saga'
ORDER BY w.business_key, s.step_number;

-- A saga compensates completed actions in reverse sequence.
SELECT step_number, step_name, compensation_command
FROM transaction_lab.saga_steps s
JOIN transaction_lab.distributed_workflows w USING (workflow_id)
WHERE w.business_key = 'order-2026-001'
  AND s.status = 'completed'
ORDER BY step_number DESC;

-- A 2PC coordinator must not make a commit decision until every participant
-- has voted prepared. A negative vote requires abort.
SELECT w.business_key,
       COUNT(*) FILTER (WHERE p.vote = 'prepared') AS prepared_votes,
       COUNT(*) FILTER (WHERE p.vote = 'abort') AS abort_votes,
       COUNT(*) FILTER (WHERE p.vote = 'waiting') AS waiting_votes,
       CASE
         WHEN COUNT(*) FILTER (WHERE p.vote = 'abort') > 0 THEN 'ABORT'
         WHEN COUNT(*) FILTER (WHERE p.vote = 'waiting') > 0 THEN 'WAIT'
         ELSE 'COMMIT'
       END AS possible_decision
FROM transaction_lab.distributed_workflows w
JOIN transaction_lab.participant_votes p USING (workflow_id)
WHERE w.pattern = 'two_phase'
GROUP BY w.workflow_id, w.business_key;

CREATE INDEX IF NOT EXISTS idx_saga_pending
ON transaction_lab.saga_steps (workflow_id, step_number)
WHERE status IN ('pending', 'failed', 'compensating');

COMMIT;
