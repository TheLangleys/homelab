-- Managed by Ansible (homelab repo, role clickhouse).
-- Brings Xolotl's tables from schema 1 (xolotl 0.6.1 to 0.7.x) to schema 2 (0.8.0), as in "Changing the table" of
-- Xolotl's NATS export guide (docs/user/nats-export.md, 0.8.0). Run only while xolotl.exchanges has no
-- request_encoding; xolotl.sql then creates the queue table and the views again. No stored rows are dropped: the queue
-- table and the views hold none, and the durable consumer keeps its place, so the stream holds rows meanwhile.
-- request_truncated and response_truncated stay; they are false for new rows.
DROP VIEW IF EXISTS xolotl.exchanges_mv;
DROP VIEW IF EXISTS xolotl.exchanges_errors_mv;
DROP TABLE IF EXISTS xolotl.exchanges_queue;

ALTER TABLE xolotl.exchanges ADD COLUMN IF NOT EXISTS request_encoding LowCardinality(String) AFTER request;
ALTER TABLE xolotl.exchanges ADD COLUMN IF NOT EXISTS response_encoding LowCardinality(String) AFTER response;
