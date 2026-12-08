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
