# H11 — trusted server media validation (first implementation)
Scope: product photographs only; no deployment or live database mutation.
H10.3 experimental audit baseline 17552d1a2231a002ee32b9cc6f81edb2d58d3b60.
H11 is not approved as a whole.

## Implemented validation core
server/media_validation.py is a Python server-only component, not a public HTTP
endpoint and not a Storage client. Pinned Pillow 13.0.0 for real decoding.
Accept only JPEG/PNG/WebP, single-frame, exactly 896 x 1200 pixels, no more
than 2 MiB at input and output. Bounded input reader, MIME signature plus
format allowlist, structural verification and separate full decode. Refuse
non-normal EXIF orientation, unsupported color modes and permissive truncated
decoder setting. Re-encode from new pixel buffer; drop metadata, including
ICC, and trailing data; preserve alpha where supported. JPEG/WebP use lossy
encoding at quality 90, so bytes and sometimes appearance may differ.
Color management/visual QA remains a commercial release gate. Reject an
oversized normalized output instead of silently resizing. Compute distinct
SHA-256 hashes for original request and normalized bytes; store only the latter
as object content digest. Generate a new canonical UUIDv4 object key on server.
No client path, digest or dimensions are trusted. Stable validation codes only.

## Required before serving real requests
1. Verify actual JWT and live administrative session (AAL2 and active role)
   before reading bytes; enforce proxy/body/read deadline and worker resource
   limits, rate limits and restricted decoder process. Dependency hash pinning,
   platform advisories, broader fuzzing and resource tests are pending.
2. Register the immutable operation and new path in a durable transaction;
   reserve the key OPEN with controlled writer admission. Serialize by
   product/key and use the same conflict predicate for all writers; reject
   closed/unknown keys. Bind validator facts to normalized digest and intent
   (requested input digest differs after re-encoding). No client can set
   VALIDATED or acknowledge an upload. H10.2/H10.3 gates remain unchanged.
3. Upload only normalized bytes with upsert=false through an authorized
   server adapter; record attempt before remote I/O, check returned object,
   verify bytes/digest and recheck session, fence/state and references before
   linking. Timeout/lost response -> REVIEW_REQUIRED, never infer absence.
4. In isolated H12/H13 environment verify real Storage ACLs and revoke
   direct application upload/link/replace/unlink bypass from migration 03.
   A service-role credential bypasses RLS; never deliver it to frontend.
   Do not introduce a delete endpoint. No automatic cleanup in MVP.
5. Integrate panel transport; original catalog-media.mjs still contains
   direct browser write methods and must NOT be activated as H11-ready.
   Existing live shop, main and active Supabase are not changed.

## Verification
tests/test_h11_media_validation.py exercises real image files generated in CI,
not mocks. See web-v2-media.yml for independent server and browser regressions.
The test suite does not prove a deployed/authenticated endpoint, actual
Storage write authorization, SQL writer admission or live integration.
