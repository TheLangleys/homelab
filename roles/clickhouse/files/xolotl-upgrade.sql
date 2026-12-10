-- Managed by Ansible (homelab repo, role clickhouse).
-- Brings Xolotl's tables from schema 1 (xolotl 0.6.1 to 0.7.x) to schema 2 (0.8.0), as in "Changing the table" of
-- Xolotl's NATS export guide (docs/user/nats-export.md, 0.8.0). Run only while xolotl.exchanges lacks an encoding
-- column, and only with the NATS consumer paused: with some views gone, ClickHouse would acknowledge rows no view
-- stores. xolotl.sql then creates the queue table and the views again. No stored rows are dropped: the queue table
-- and the views hold none, and the stream holds rows meanwhile. Safe to run again after a partial run.
-- request_truncated and response_truncated stay.
-- The queue table first: it stops reading once dropped, and waits for a batch it is inserting, which still goes
-- through all its views. Dropping a view first would leave a read with only the others.
DROP TABLE IF EXISTS xolotl.exchanges_queue;
DROP VIEW IF EXISTS xolotl.exchanges_mv;
DROP VIEW IF EXISTS xolotl.exchanges_errors_mv;

ALTER TABLE xolotl.exchanges
    ADD COLUMN IF NOT EXISTS request_encoding LowCardinality(String) AFTER request,
    ADD COLUMN IF NOT EXISTS response_encoding LowCardinality(String) AFTER response;
