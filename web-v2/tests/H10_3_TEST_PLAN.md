# H10.3 — consolidated fixture coverage and release gates
Audit cut: 2026-12-09. This is a coverage map, not a release authorization.
Authoritative evidence for current SQL: PostgreSQL 17 workflow 48327743051,
job 148387377294, tested commit 0fae556f8861db08ff01ad7f9cbc69205f12aaea.
https://github.com/boutiqueladosur/TIMELESSTCO/actions/runs/48327743051
The initial syntax failure 48327582135 was corrected and rerun. Earlier
historical results remain in docs/H10_3_CLEANUP_BARRIER.md. No production I/O.

## B matrix (coverage, not a count of passing groups)
| Case | Tested fixture coverage | Remaining release gate |
| --- | --- | --- |
| B01 | Link wins concurrent race; retirement blocked | Real server writer admission |
| B02 | Retirement wins; new reference rejected | Actual Storage/API paths and privileged bypass |
| B03 | Rollback race and integrated parent/child/key/event rollback | Real replacement transaction |
| B04 | Initial grace, shortening rejected, renewed 24h grace V03, rollback V02 | Exact time boundary, clock anomalies, verified remote drain |
| B05 | Pending/uncertain writers, unknown drain; A10 and V06 product conflict | Product-wide predicates consistent across all entrypoints; late remote writes |
| B06 | Draft/inactive category reference blocks; injected inconsistent reference A08/V06 | Actual runtime actor sees all references through bounded service |
| B07 | Direct replace, unlink, product cascade rejected in fixtures | Multi-key replacement, lock order including FK/trigger locks, concurrency retries |
| B08 | Timeout, network, lost response, success only in memory; expiry, one reviewed verification | Real external evidence and service identity; no physical delete required for MVP |
| B09 | Closed tombstone cannot reopen/delete/reinsert; restart; one-use authorization and frozen result | Legacy admission/backfill and actual key reuse prevention |
| B10 | Simulated direct upload/delete denied, image DML revoked; ACL/RLS tested | Actual Supabase/API/Storage policies, BYPASSRLS trust boundary and real MFA |
| B11 | Dry run non-mutating and diagnostic | Not a deletion permit; not a global consistent snapshot |
| B12 | Normal restart; full private state snapshots, expired simulation recovery, 15 retry reports | Forced crash, actual external recovery/late writer reconciliation |

B04/B05/B07/B09/B10 remain partial; B08/B12 proven only within the simulation
and normal restart scope. Do not label the complete B01–B12 production matrix green.

## Other verified groups
- R01–R10: independent reporting after rollback, deduplication, provenance, immutable DML, concurrent replay, restart, failed audit connection and ACL.
- A01–A16: fixture administrative role/session/AAL, stale versions, reference/open/missing gate/writer conflicts, concurrent authorization, replay, expiry/consumption, rollback, restart, no deletion.
- V01–V08: mismatched evidence/stale version/MFA, rollback, competing completion, new grace, inconclusive result, unconsumed authorization, fresh conflicts, ACL and persistence. 12 authorization denials and 3 completion denials persisted.
- See H10_2_TEST_PLAN.md for historical T01–T16, C01–C08 and the baseline C02 reproduction.

## Reproducible execution
Use .github/workflows/web-v2-h103.yml on web-v2 only. The fixture database
must be a disposable local PostgreSQL instance; never point it at a forwarded
or managed database. The pipeline creates synthetic auth/storage relations,
runs migrations 01–03, commits H10.2 only in the fixture, executes reversible
H10.3, then commits test drafts only for concurrency and restarts. The draft
source ends in ROLLBACK. No external API calls or credentials. Test-only
inconsistent states are injected by owner inside rolled-back transactions.
The SQL tests do not certify Supabase's managed Auth/Storage implementation.

## Contract to carry into H11
PZ010 stale lease/version/consumed authorization; PZ012 resource/preflight
blocked; PZ011 immutable state/audit; 42501 permission denied. These are
controlled fixture outcomes, not an exhaustive mapping of native SQL errors.
A stale completion may receive PZ012 if preflight sees changed status.
Key lock precedes operation lock, clock after both; wider FK/trigger order
still needs review. Quarantine and simulation preflight currently scope
writers by path, retry preflight also by product. Unify before activation.
No new runtime grants; no DELETING/DELETED. An evidence UUID is a synthetic
reference, not a trusted attestation. Expired authorization stays frozen.
One lifetime authorization, ten-minute validity, no automatic second cycle.
Freeze experimental development here; prioritize H11 server validation and
controlled writer/link admission, H12 real isolated Storage, H13 real session
and privilege checks. Keep physical deletion out of the commercial MVP.
