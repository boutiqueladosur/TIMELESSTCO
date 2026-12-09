# TIMELESS WEB V2 — H10.3 experimental audit cut, 2026-12-09

## Current decision (supersedes historical phase notes)
Freeze the H10.3 simulation scope and proceed to H11 design only, not production deployment. No physical deletion, no automatic retries, no real evidence verification. Ten public tables, four proposed technical private tables (media_operations, media_operation_events, media_keys, media_rejected_attempts) in disposable fixtures only. Root ERP, orders, reservations and live shop are out of scope. Main baseline: 19405476dfb1a6c22c8b63adf1c941f1b693e665. Do not apply any draft to active Supabase.

## Verified evidence and limits
- H10.2: run 48181296442 / job 147884643330, commit 2d14433bc74f38a751f69996704016a6d3085785: phase SQL 01–03, T01–T16, C01–C08, restart and 15 Node mock tests passed. Baseline C02 reproduced expired renewal; corrected C02 returned PZ010. Restart recovery was reversible; a normal restart is not a forced crash test.
- H10.3: run 48327743051 / job 148387377294, tested commit 0fae556f8861db08ff01ad7f9cbc69205f12aaea: successful barrier, integrated retirement, B08 simulation, R01–R10, A01–A16, V01–V08 and restart checks. Prior run 48327582135 failed on a malformed SQL dollar delimiter; corrected before success. Evidence details: docs/H10_3_CLEANUP_BARRIER.md section 13 and tests/H10_3_TEST_PLAN.md.
- The 16 A, 10 R and 8 V groups are fixture coverage, not production certification. B matrix remains partially covered. Rejections after rollback and all 15 retry-related denial reports persisted across restart.
- PostgreSQL 17 transactions, locks, ACL and RLS are real in CI; Auth claims/sessions, Storage metadata, writer drain and external outcomes are simulated. No signed JWT verification, real MFA, live service identity, bytes or Storage API are established.

## Review of consistency and residual risks
- Locks: H10.3 functions take key then operation, read the clock after locks for lease decisions. PZ010 = stale/expired lease or version and consumed authorization; PZ012 = blocked resource/preflight; PZ011 = immutable state/event; 42501 = forbidden access. A repeat completion can receive PZ012 if the first already changed status, rather than PZ010. Native unique/check violations remain possible on raw owner DML; this is not a public error contract.
- Grace: close/retire at least 24h; confirmed simulation atomically extends both deadlines and versions; uncertain outcome retains old deadline and remains blocked. One lifetime authorization per child, ten-minute window, same session; consumed/expired/final results cannot be reissued. Exact boundary and clock rollback tests remain unproven.
- Writer conflict: retry preflight is conservative product-wide; older dry-run/quarantine/simulation checks are path-scoped. Dry-run is diagnostic only, not a permission or consistent global writer snapshot. No real writer admission serialization or trusted drain. Unify predicates at H11 before any runtime activation; keep physical deletion off.
- Replacements/cascades: direct reference mutation blocked in tested roles/fixtures. Multi-key replace, global lock order across FK cascades and controlled writer admission are not implemented/tested. Key-before-operation is not a complete deadlock proof (row triggers and FK locks also matter).
- Tombstones: ordinary DML cannot reopen/delete/reuse closed key, and restart preserves the gate. Legacy backfill, actual Storage key reuse/late writes and privileged bypass are unverified.
- Access: H10.3 restrictive policies and revokes exist ONLY in the reversible draft/CI. Migration 03 still has direct staff upload and administrator delete policies; not a global physical-deletion disablement on an active project. BYPASSRLS/owner and service credentials are a privileged trust boundary. No production service role or runtime grant has been provisioned.
- Rejection ledger records trusted reporter assertions after rollback, not independent proof of the original SQL error or identity. A failed audit connection is surfaced; real alert/outbox not implemented. Privileged owners can disable triggers; no claim of absolute tamper-proofness.
- Result evidence UUID and outcome enum are synthetic assertions. Frozen result blocks new simulation even after grace; no DELETING/DELETED, no second cycle. H11 must validate actual evidence and bound service identity before release.

## Next commercial scope
H11: trusted server-side byte/decode/size/dimensions validation; controlled writer and link admission, enforce closed keys, remove direct write bypass. H12: real isolated Storage tests and ACLs; no physical deletion required for commercial MVP. H13: real MFA/session invalidation, privileges and concurrency. H14: banner/logo media. H15: admin panel. H16: store integration. H17: final audit and publication. Keep automatic physical cleanup out of MVP; do not expand ERP. Signed URL TTL leaves residual access until expiry. Existing client validation is not server proof.

## Historical observations (not fresh inspection)
The following report is preserved for provenance; historical pending statements are not the current experimental status.

# TIMELESS WEB V2 — audit status, 2026-12-08

Scope: independent TIMELESS-WEB-V2 project (mwfmuzctogvzdttatfbh), not root ERP migrations or live shop. Exactly ten public tables, no orders or reservations. No production deployment.

## Historical phase 1 (not current permissions)
Proyecto exclusivo mwfmuzctogvzdttatfbh. No ejecutar migraciones ERP de la raíz. Prueba reversible CATALOG_SCHEMA_REVERSIBLE_PASSED. Acceso cerrado, RLS activa. Lectura pública, autorización administrativa, captura automática de auditoría y storage pendientes. Sin pedidos ni reservas.

## Current evidence
- Migrations 01–03 define schema, staff/public RLS, MFA/session checks, audit triggers and private product media. Existence of ten tables, private bucket and four storage policies was confirmed by read-only inspection on 2026-12-08.
- Client module and 15 mocked unit regressions: GitHub Actions run 48168388602 (commit f1fe65d0f3c2ed326b9ef8854e08217ac59edc40) passed 15/15. This is not real Storage integration evidence.
- SQL tests are phase-specific. Phase 1 expects grants closed and must not run as a final-state test after phases 2–3. Phase 3 source has the complete `returning id into c;` statement. Its empty-bucket visibility check assumes isolated fixtures and is not a populated-catalog access test.
- Read-only media inventory at 2026-12-08: 0 object metadata records, 0 image references, 0 older candidates, 0 recent or unknown candidates, 0 missing object metadata. Empty inventory does not prove cleanup correctness.
- `ops/media_inventory_readonly.sql` is diagnostic only. 24-hour threshold is provisional, not a deletion authorization.

## Release gates
H10: durable reconciliation with coordination of all writers and re-verification, never SQL object deletion. No automatic cleanup implemented.
H11: trusted server-side validation and enforcement of file bytes, decoded dimensions and limits; remove direct upload bypass before release.
H12: actual Storage API integration tests (upload, link, read, unlink, delete, RLS and concurrency).
H13: real MFA/session invalidation and load tests; evaluate indexed native UUID comparison instead of casting s.id to text, without relaxing fail-closed authorization.
Signed URLs: short TTL is intentional; cached or already issued access is a residual risk; no immediate revocation guarantee.
Product object keys are immutable by design. CMS banner/logo storage is not implemented. Existing IDs accept non-nil lowercase UUID format; newly generated object keys must be UUID v4. Alt length counts Unicode code points.
Panel/store integration remains pending. See docs/MEDIA_CONTRACT.md. No changes to production or database schema in this audit update.

## PostgreSQL CI evidence — 2026-12-08
Run 48181296442, job 147884643330, tested commit 2d14433bc74f38a751f69996704016a6d3085785: SUCCESS. https://github.com/boutiqueladosur/TIMELESSTCO/actions/runs/48181296442
First run 48181176682 reproduced C02 baseline but stopped on malformed dollar-quote delimiters in three trigger functions. The source correction changed only those delimiters. Second run: phase SQL 01–03 passed; C02 baseline reproduced expired renewal; revised C02 rejected PZ010 with state and event count unchanged; T01–T16 passed; C01–C08 passed; restart snapshot matched and reversible expired-lease recovery passed; Node media tests 15/15 passed. H09 separate run 48181296317 succeeded.
Evidence scope: real PostgreSQL 17 transactions, ACL/RLS and locks with simulated Auth/session and Storage metadata; no real Supabase Auth verification, Storage bytes/API, or actual worker login binding. C08 and restart recovery cover SQL state only. Existing active leases are deliberately preserved. H10.2 SQL fixture gate passed; not a deployed migration or full H10.2 production approval. Trusted server identity binding and managed Supabase verification remain pending; H10.3/H11 and physical deletion not activated. Ten public tables unchanged; two private technical tables exist only in ephemeral CI. main and shared Supabase untouched.
