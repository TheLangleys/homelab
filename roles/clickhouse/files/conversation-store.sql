-- The deployment provisions conversations_writer and conversations_reader before applying this file.
CREATE DATABASE IF NOT EXISTS conversations;
CREATE DATABASE IF NOT EXISTS conversations_work;

-- A thread reads at least one granule at a time. The default of 10 MB for each of 16 threads would take most of what
-- a search needs, so the granules of messages and vectors aim at 1 MiB. ClickHouse fixes this when it creates a table:
-- on a store that has the tables, applying this file again leaves it as it was, for new parts too.
-- The words of a text, in the index and in its token count: every sign beyond ASCII becomes a space, as the tokenizer
-- splits at ASCII signs alone, and letters are folded as Unicode compares them without case. A search has to fold its
-- question and the texts it scores in the same way, or it counts other words than the index finds. Applying this file
-- again leaves an existing table with the words it has.
CREATE TABLE IF NOT EXISTS conversations.messages
(
    session String,
    conversation_id String,
    generation UInt64,
    position UInt32,
    source LowCardinality(String),
    at DateTime64(9, 'UTC'),
    role Enum8('user' = 1, 'assistant' = 2, 'tool' = 3, 'system' = 4),
    kind Enum8('text' = 1, 'reasoning' = 2, 'tool_call' = 3, 'tool_result' = 4, 'injected' = 5, 'summary' = 6, 'other' = 7),
    harness LowCardinality(String),
    model LowCardinality(String),
    client_id LowCardinality(String),
    cwd String,
    thread String,
    parent_conversation_id Nullable(String),
    text String,
    text_hash String,
    token_count UInt64 MATERIALIZED length(tokens(normalizeUTF8NFKCCasefold(replaceRegexpAll(toValidUTF8(text), '[^\\p{L}\\p{M}\\p{N}\\p{Cf}\\x00-\\x7F]+', ' ')), 'splitByNonAlpha')),
    redactions UInt32,
    source_ref String,
    INDEX text_idx text TYPE text(tokenizer = splitByNonAlpha, preprocessor = normalizeUTF8NFKCCasefold(replaceRegexpAll(toValidUTF8(text), '[^\\p{L}\\p{M}\\p{N}\\p{Cf}\\x00-\\x7F]+', ' ')))
)
ENGINE = MergeTree
ORDER BY (session, generation, conversation_id, position)
SETTINGS index_granularity_bytes = 1048576;

CREATE TABLE IF NOT EXISTS conversations.published
(
    session String,
    generation UInt64,
    rules UInt32,
    record_count UInt64,
    records_hash String,
    gaps Array(Tuple(conversation_id String, position UInt32, reason String, source_ref String))
)
ENGINE = MergeTree
ORDER BY (session, rules, generation);

-- One row makes a set of rules current, and binds its number to the scanner that made what readers then see.
CREATE TABLE IF NOT EXISTS conversations.rules
(
    version UInt32,
    fingerprint String
)
ENGINE = MergeTree
ORDER BY version;

CREATE TABLE IF NOT EXISTS conversations.embeddings
(
    text_hash String,
    piece UInt32,
    model LowCardinality(String),
    vector Array(BFloat16),
    CONSTRAINT embedding_dimensions CHECK length(vector) = 1024
)
ENGINE = ReplacingMergeTree
ORDER BY (text_hash, piece, model)
SETTINGS index_granularity_bytes = 1048576;

CREATE TABLE IF NOT EXISTS conversations_work.items
(
    item_hash String,
    role LowCardinality(String),
    type LowCardinality(String),
    text String,
    call_id String,
    original_json String
)
ENGINE = ReplacingMergeTree
ORDER BY item_hash;

CREATE TABLE IF NOT EXISTS conversations_work.records
(
    id String,
    session String,
    source LowCardinality(String),
    harness LowCardinality(String),
    client_id LowCardinality(String),
    cwd String,
    parent_session Nullable(String),
    at DateTime64(9, 'UTC'),
    model LowCardinality(String),
    request_items Array(Tuple(
        item_hash String,
        source_record_number Nullable(UInt64),
        at Nullable(DateTime64(9, 'UTC')),
        model Nullable(String),
        cwd Nullable(String)
    )),
    output_items Array(Tuple(
        item_hash String,
        source_record_number Nullable(UInt64),
        at Nullable(DateTime64(9, 'UTC')),
        model Nullable(String),
        cwd Nullable(String)
    )),
    outcome Enum8('read' = 1, 'cut' = 2, 'skipped' = 3, 'failed' = 4),
    reason String
)
ENGINE = ReplacingMergeTree
ORDER BY (session, id);

CREATE TABLE IF NOT EXISTS conversations_work.runs
(
    number UInt64
)
ENGINE = MergeTree
ORDER BY number;

CREATE TABLE IF NOT EXISTS conversations_work.suppressed
(
    number UInt64,
    value String,
    sessions Array(String)
)
ENGINE = MergeTree
ORDER BY number;

GRANT SELECT ON xolotl.exchanges TO conversations_writer;
GRANT SELECT ON xolotl.exchange_parts TO conversations_writer;
GRANT SELECT, INSERT, ALTER DELETE ON conversations.* TO conversations_writer;
GRANT SELECT, INSERT, ALTER DELETE ON conversations_work.* TO conversations_writer;

-- Lock the reader's query settings. Homelab also caps its query and user memory.
CREATE SETTINGS PROFILE OR REPLACE conversations_reader_readonly
SETTINGS readonly = 1 CONST TO conversations_reader;

-- Use a separate non-login identity for the reader-facing data views. Their row
-- policies apply before caller expressions reach messages or embeddings.
CREATE USER IF NOT EXISTS conversations_view_owner IDENTIFIED WITH no_password HOST NONE;
GRANT SELECT ON conversations.messages TO conversations_view_owner;
GRANT SELECT ON conversations.embeddings TO conversations_view_owner;
GRANT SELECT ON conversations.current_publications TO conversations_view_owner;
GRANT SELECT ON conversations.current_search_messages TO conversations_view_owner;
REVOKE SELECT ON conversations.current_messages FROM conversations_view_owner;

-- Publication and withdrawal both apply to the whole session. A withdrawal
-- also covers generations under rules that have yet to become current.
CREATE OR REPLACE VIEW conversations.current_publications
DEFINER = conversations_writer SQL SECURITY DEFINER AS
SELECT p.session AS session, p.generation AS generation, p.gaps AS gaps
FROM conversations.published AS p
LEFT JOIN
(
    SELECT arrayJoin(sessions) AS session, max(number) AS withdrawn_through
    FROM conversations_work.suppressed
    GROUP BY session
) AS w ON p.session = w.session
WHERE p.rules = (SELECT maxOrNull(version) FROM conversations.rules)
    AND p.generation > coalesce(w.withdrawn_through, 0)
ORDER BY p.generation DESC
LIMIT 1 BY p.session
-- Keep caller expressions outside publication and withdrawal selection. The
-- outer limit is the largest UInt64 and leaves the number of rows unchanged.
LIMIT 18446744073709551615;

CREATE ROW POLICY OR REPLACE conversations_visible_messages ON conversations.messages
FOR SELECT USING (session, generation) IN (SELECT session, generation FROM conversations.current_publications)
TO conversations_view_owner;

-- The loader reads the base tables. Give it an explicit policy so this does not
-- depend on users_without_row_policies_can_read_rows on the server.
CREATE ROW POLICY OR REPLACE conversations_writer_messages ON conversations.messages
FOR SELECT USING 1 TO conversations_writer;

-- Searches use the same row policy without joining publications for gaps.
CREATE OR REPLACE VIEW conversations.current_search_messages
DEFINER = conversations_view_owner SQL SECURITY DEFINER AS
SELECT
    session, conversation_id, generation, position, source, at, role, kind,
    harness, model, client_id, cwd, thread, parent_conversation_id,
    text, text_hash, token_count, redactions, source_ref
FROM conversations.messages;

CREATE OR REPLACE VIEW conversations.current_messages
DEFINER = conversations_view_owner SQL SECURITY DEFINER AS
SELECT
    m.session AS session,
    m.conversation_id AS conversation_id,
    m.generation AS generation,
    m.position AS position,
    m.source AS source,
    m.at AS at,
    m.role AS role,
    m.kind AS kind,
    m.harness AS harness,
    m.model AS model,
    m.client_id AS client_id,
    m.cwd AS cwd,
    m.thread AS thread,
    m.parent_conversation_id AS parent_conversation_id,
    m.text AS text,
    m.text_hash AS text_hash,
    m.token_count AS token_count,
    m.redactions AS redactions,
    m.source_ref AS source_ref,
    arrayFilter(gap -> gap.conversation_id = m.conversation_id, p.gaps) AS gaps
FROM conversations.messages AS m
-- The join reads current_publications again, after the row policy on
-- conversations.messages. If a publish or a rules switch lands in between, an
-- INNER JOIN on generation drops the rows and a LEFT JOIN on it returns empty
-- gaps. Joining on the session alone keeps the rows, with the gaps of the
-- publication next to them.
LEFT JOIN conversations.current_publications AS p ON m.session = p.session;

-- Every search by meaning holds this set of texts in memory. A 128-bit hash of the 64-character key takes less than half
-- its room, and the search view spares the join for gaps.
CREATE ROW POLICY OR REPLACE conversations_visible_embeddings ON conversations.embeddings
FOR SELECT USING sipHash128(text_hash) IN
(
    SELECT sipHash128(text_hash) FROM conversations.current_search_messages
    WHERE kind = 'text' AND role IN ('user', 'assistant')
)
TO conversations_view_owner;

CREATE ROW POLICY OR REPLACE conversations_writer_embeddings ON conversations.embeddings
FOR SELECT USING 1 TO conversations_writer;

-- Read without FINAL: duplicate rows are the same text embedded twice and do
-- not change a nearest-piece ranking, while FINAL exceeds the reader's 1 GiB
-- memory cap as the store grows.
CREATE OR REPLACE VIEW conversations.current_embeddings
DEFINER = conversations_view_owner SQL SECURITY DEFINER AS
SELECT text_hash, piece, model, vector
FROM conversations.embeddings;

CREATE USER IF NOT EXISTS conversations_question_owner IDENTIFIED WITH no_password HOST NONE;
GRANT SELECT(value) ON conversations_work.suppressed TO conversations_question_owner;

CREATE OR REPLACE VIEW conversations.question_is_clean
DEFINER = conversations_question_owner SQL SECURITY DEFINER AS
SELECT countIf(position({question:String}, value) > 0) = 0 AS is_clean
FROM conversations_work.suppressed;

GRANT SELECT ON conversations.current_messages TO conversations_reader;
GRANT SELECT ON conversations.current_search_messages TO conversations_reader;
GRANT SELECT ON conversations.current_embeddings TO conversations_reader;
GRANT SELECT ON conversations.question_is_clean TO conversations_reader;

-- Give the status view a non-login owner so the writer receives only activity counts and error names.
-- SHOW TABLES on both databases is required for system.mutations to see their deletes.
CREATE USER IF NOT EXISTS conversations_activity_owner IDENTIFIED WITH no_password HOST NONE;
GRANT SELECT ON system.processes TO conversations_activity_owner;
GRANT SELECT ON system.mutations TO conversations_activity_owner;
GRANT SHOW TABLES ON conversations.* TO conversations_activity_owner;
GRANT SHOW TABLES ON conversations_work.* TO conversations_activity_owner;

CREATE OR REPLACE VIEW conversations.loader_activity
DEFINER = conversations_activity_owner SQL SECURITY DEFINER AS
SELECT
    (
        SELECT count() FROM system.processes
        WHERE user = 'conversations_writer' AND http_user_agent = 'conversation-loader'
    ) AS running_queries,
    (
        SELECT count() FROM system.mutations
        WHERE database IN ('conversations', 'conversations_work') AND NOT is_done
    ) AS unfinished_mutations,
    -- Keep one entry per failing delete so the caller can compare the list length with unfinished_mutations.
    -- Return only the error name because the detailed message can quote a row.
    (
        SELECT arraySort(groupArray((concat(database, '.', table), latest_fail_error_code_name))) FROM system.mutations
        WHERE database IN ('conversations', 'conversations_work') AND NOT is_done AND latest_fail_reason != ''
    ) AS failing_mutations;

GRANT SELECT ON conversations.loader_activity TO conversations_writer;
