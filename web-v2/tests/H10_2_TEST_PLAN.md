# H10.2 — test plan and promotion gates

**Historical H10.2 test plan.** The PostgreSQL CI evidence at the end supersedes earlier unexecuted/pending test statements. The H10.3 successor is covered by H10_3_TEST_PLAN.md. Neither draft is a deployed migration.
Status: authored and expanded, not executed. Current role-enabled draft: 6d92edd7cbc8caaa369c6460f49dd5535e980c9b; post-lock intermediate d63c668110c68ca894809a841bff12a687ee55e4; original baseline a989201bf4e926b9a8d6420d71fabee73de7e23c.
Do not use the production or existing shared V2 database. Use a disposable local Supabase-compatible instance with migrations 01–03 already applied, a privileged test connection and no commercial data. Do not expose private tables or functions. Never create real Storage objects in this SQL suite.

## Reversible suite
The draft is intentionally wrapped in BEGIN/ROLLBACK. The regression body in h10_2_draft_regression.sql must run before that final rollback. The exact source is unchanged. Assemble from repository root:
```sh
set -eu
test "$(tail -n 1 web-v2/drafts/H10_2_media_operations.sql)" = 'rollback;'
{ sed '$d' web-v2/drafts/H10_2_media_operations.sql
  cat web-v2/tests/h10_2_draft_regression.sql
  printf '\nrollback;\n'
} > /tmp/h102-test.sql
# Local disposable Supabase connection ONLY; confirm target independently.
psql "$H102_DISPOSABLE_DATABASE_URL" -X -v ON_ERROR_STOP=1 -f /tmp/h102-test.sql
```
Expected notice H102_DRAFT_REGRESSION_PASSED, followed by ROLLBACK. After reconnecting, confirm to_regclass('private.media_operations') IS NULL if it did not exist before. If psql exits on error, connection close rolls back. Never run the test body separately. Fixture JWT claims emulate existing SQL regressions; they do not establish real Auth/MFA session behavior. Storage counts are a limited metadata side-effect check, not proof of physical byte integrity. Lease conflict cases are sequential, not true concurrency.

## Actual concurrent tests (harness authored; not executed)
Use a disposable database only, initialize draft without rollback and commit test-only fixture setup, then tear down entire instance. Never promote this setup to a shared environment. Each test needs independent connections, deterministic barrier/lock coordination and a third observer if needed; use unique fixture IDs, lock_timeout/statement_timeout and exact SQLSTATE checks.
A. Same actor, same key and same request: two concurrent registrations, one row with same id, image_id, hash and path. Repeat with altered input hash/alt and same key; loser gets 22023 Idempotency conflict. Verify READ COMMITTED and document serialization retry at stricter isolation.
B. A claims row and holds transaction, B attempts claim; after A commits, B receives PZ010. If A rolls back, B may acquire. Exactly one committed owner. No external I/O.
C. A holds row lock, B begins renew/mark_review just before expiry with a matching fence; release lock only after actual expiry. B must not renew or transition using stale pre-lock time. The original baseline captured clock_timestamp() before UPDATE. Revised draft acquires FOR UPDATE before reading the clock in all four lease functions; this remains unverified until the same concurrent scenario runs against both versions. Also test expiry-to-review racing renewal.
D. A renews, B presents old state_version; reject. Expired owner cannot reacquire or complete. An expired lease does not cancel remote network operations; remote late write safety is H10.3/H11.
E. Real two-replace race, parent/child retirement, link barrier and cleanup grace: intentionally NOT executable until H10.3/H11 implement authorized link, retire and delete transitions; both losing/winning keys traced without deletion.

## Blocking promotion tests, NOT claimed as passing
- Intent immutability: after registration, attempts to mutate actor/principal, request hash, key, kind, product/image IDs, target/previous path, input metadata or parent must fail, including trusted runtime role. Revised draft has an explicit mutable-field allowlist, monotonic state version checks, freeze after REVIEW_REQUIRED, and delete/truncate guards. T13 tests selected immutable fields and deletion. Privileged database owners can still disable triggers; verify complete field coverage and least-privilege runtime access before promotion.
- Immutable audit: register, claim, renew, expiry and review transitions produce attributable audit evidence (same DB transaction); failed transitions produce no committed false event. Revised draft captures events in a separate private.media_operation_events table, with RLS, append-only DML guards and unique operation/state version. T14/T15 cover evidence, rollback and tamper rejection. No modification of public.audit_logs. A second private table is a deliberate design decision; service identity binding and permissions remain pending.
- Least privilege: real trusted service role, with only approved entrypoints; direct SELECT/INSERT/UPDATE/DELETE/TRUNCATE of operations denied to clients. Current draft defines NOLOGIN request, worker and constrained executor roles; T16 checks ACL and actual entrypoints. No real service login, membership or credential provisioned. Trusted identity mapping and security advisor review remain pending. No fake JWT in production.
- Server digest: client-provided requested_sha256 is intent metadata only; H11 verifies actual bytes; no client can enter VALIDATED. H102 phase gate must block all future states and cleanup rows until explicitly replaced by reviewed migration.
- Durable persistence/restart and full concurrency: require disposable committed test instance; rollback test cannot establish persistence across reconnect.
- No production changes, ten public tables, no orders/reservations/ERP. No physical deletion allowed. Do not release until H10.2/H10.3/H11/H12/H13 checks pass.

## Revision scope
T01–T12 retained; T13–T15 added for immutable intent, transactional event evidence and immutable event ledger. The expiration fixture increments state_version as required by the guard. Run baseline concurrency separately from the revised draft; the expanded suite expects the new triggers. All 15 SQL groups remain unexecuted. No migration applied, no runtime service grants, no Storage writes. Two proposed private tables, ten public tables unchanged.

## Role and concurrency revision
T16 adds role attributes, table/column/sequence/function ACL checks and execution of restricted entrypoints. The new roles are only part of the reversible draft. The request and worker roles have EXECUTE on disjoint entrypoints, no direct table writes or reads, and no membership in timeless_h102_executor. The function owner has explicit RLS, bounded table rights, catalog lookup columns and event INSERT only; trigger functions stay invoker. Runtime credentials and trusted JWT/worker binding are not provisioned. No proof of runtime isolation until tested.

`h10_2_concurrency.py` implements C01–C08 with three connections, bounded timeouts and lock observation. Run only against a genuinely disposable loopback PostgreSQL instance with Supabase-compatible migrations and committed test-only draft, a database named h102_disposable_*, H102_CONFIRM_DISPOSABLE matching that database, and psycopg 3 installed in an isolated test environment. The prefix/loopback check is not proof of disposability; do not use port forwards to remote databases. Test fixture rows are deliberately left in this database because intent/event deletion is blocked; destroy the disposable instance afterward. C02 is the specific baseline reproduction: the full revised harness assumes locking before predicate evaluation, and some other cases (e.g. C04) may fail to observe a block in the baseline, which is a harness mismatch rather than proof of a security defect. To compare C02 alone, use a separate baseline run with C01 and C02 or a focused runner. No remote Storage requests, real Auth verification or restart test. Record SQLSTATEs and actual execution logs before claiming pass.

16 sequential SQL groups and eight concurrent scenarios were initially authored; see verified CI evidence below. The original 15 Node media tests passed earlier, not re-run in this revision. Prior SQL phase tests must be run at their respective migration stages. No schema changes in shared Supabase, no production deployment. H10.2 remains blocked on actual tests and review.

## PostgreSQL CI evidence — 2026-12-08
Run 48181296442, job 147884643330, tested commit 2d14433bc74f38a751f69996704016a6d3085785: SUCCESS. https://github.com/boutiqueladosur/TIMELESSTCO/actions/runs/48181296442
First run 48181176682 reproduced C02 baseline but stopped on malformed dollar-quote delimiters in three trigger functions. The source correction changed only those delimiters. Second run: phase SQL 01–03 passed; C02 baseline reproduced expired renewal; revised C02 rejected PZ010 with state and event count unchanged; T01–T16 passed; C01–C08 passed; restart snapshot matched and reversible expired-lease recovery passed; Node media tests 15/15 passed. H09 separate run 48181296317 succeeded.
Evidence scope: real PostgreSQL 17 transactions, ACL/RLS and locks with simulated Auth/session and Storage metadata; no real Supabase Auth verification, Storage bytes/API, or actual worker login binding. C08 and restart recovery cover SQL state only. Existing active leases are deliberately preserved. H10.2 SQL fixture gate passed; not a deployed migration or full H10.2 production approval. Trusted server identity binding and managed Supabase verification remain pending; H10.3/H11 and physical deletion not activated. Ten public tables unchanged; two private technical tables exist only in ephemeral CI. main and shared Supabase untouched.
