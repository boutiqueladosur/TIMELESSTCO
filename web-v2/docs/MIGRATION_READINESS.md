# TIMELESS TCO V2 — migration readiness
Commercial candidate, not a production deployment. Preserve the existing
TIMELESS commercial repository, DNS, active database and asset URLs.

## Verified inventories
- Target TIMELESS-WEB-V2 (mwfmuzctogvzdttatfbh): ten public tables;
  0 products, categories, image references, catalog objects, Auth users or active
  admin profiles at the read-only inspection. No data was changed.
- The older development project (ulfjwgabopegkadpaxem) is not the production
  source: 0 products, categories, image references and objects.
- The authentic commercial repository is boutiqueladosur/TIMELESS/main;
  its index catalog JSON-LD lists 14 products. The individual public product
  pages contain SKU, price snapshot, availability, descriptions and 4 image
  references per product. ops/migration-catalog-review.json preserves 14
  records and 56 photo references with source Git blob hashes. This is a
  historic SEO snapshot, NOT live stock, sale prices or a database export.
- The original catalog actually reads the separate source project
  nfphzvcwxyfkbucwwlcx via public-data.js/catalogo-publico.js. That source
  is not among the two projects visible to the currently connected Supabase
  account. Obtain an authorized export from the owner before importing.
  Do not infer exact quantities from schema.org InStock/OutOfStock.

## Administrative candidate
GitHub Actions run 48679941389, jobs 149627813767 and 149627814308,
commit 93da51bac343d760bc436da8e7401686d72d2584: client 15/15, commercial
5/5, admin transport 5/5, server validator 14/14; successful. Admin tests use
mock HTTP responses, not actual Supabase sessions. No deployment.
- preview/admin.html, admin.mjs and src/admin-api.mjs: password sign-in,
  explicit TOTP enrollment or challenge, server-authoritative own-profile
  RLS check, per-operation role recheck and user JWT only. Session token
  in memory; no automatic refresh, no browser storage, no service key.
  Product/category/content create/update, settings restricted to admins,
  CAS by updated_at and one returned row; archive rather than delete.
- preview/public-config.mjs uses only the enabled publishable target key.
  preview/index.html reads real public catalog (empty until imported);
  index.html?demo=1 remains fictitious. No live panel write has been tested.
- To run locally extract artifact, serve its root with python -m http.server
  8000, navigate to http://localhost:8000/preview/index.html?demo=1 for
  demonstration or /preview/admin.html for configured access. Do not expose
  a dev server to the network (use --bind 127.0.0.1).
- Media upload/link remains deliberately disabled: the decoder is ready but
  the server admission, Storage adapter, read/gallery integration and
  direct-write policy cutover are not. No physical delete.

## Cutover checklist — ALL required before public migration
1. Obtain authorized source export of categories, products/SKU/current prices,
   stock, active status, full image metadata, CMS/settings and legal pages.
   Obtain original asset bytes. Validate counts, unique SKUs, exact dimensions,
   hash, ownership, approved legal content and backup. No ERP/order data.
2. Provision the actual owner in target Auth; bind active admin profile to
   their verified user ID, enroll MFA and test revoked/expired/non-admin.
   Never share passwords or factor secrets in repository or chat.
3. Finish H11 authorized server-only upload/link and immutable path admission;
   complete H12/H13 real isolated Storage, MFA/session, policy and concurrency
   tests. Disable direct photo write bypass in a tested cutover; retain files.
4. Import target catalog as drafts, then verified images and content. Check
   counts, SKU, stock and hashes against source export. Test actual admin save
   and reload, storefront gallery, links, mobile, accessibility, legal and
   consultation bag. Import may only publish after approval; no stock reserve.
5. Review release with separate preview host; preserve source snapshots and
   rollback target. Only switch DNS/deployment after owner approves. Keep
   old site until parity verified. No actual migration has been performed.

## December 11 — actual catalog and media preparation
The public catalog snapshot run 48682516844 retrieved 14 active product rows
and 56 photo references. The guarded stage_public_catalog.sql was executed in
TIMELESS-WEB-V2 only; read-only verification confirmed 14 draft products,
4 inactive categories, total snapshot stock 14, 0 linked photos, 0 bucket objects,
0 Auth users and 0 active profiles. TCO-007-LEO had no source category and is
in an inactive review category. Source project and domain unchanged.
The public snapshot is not a full privileged database export; recheck stock and
publication flags immediately before cutover.

Media preparation run 48791908904 (job 150006908489): first strict pass 36/56;
20 needed adaptation. Twelve failed dimensions and eight exceeded 2 MiB.
Run 48792404965 (job 150008649161, commit 28d4ab7f82c3b21396c927f89d959d8a8755623b):
56/56 technical validation, 20 aspect-preserving adaptations with neutral
padding (16 larger images, 4 lower-resolution images), no crop, no rejected
images. Originals retained. All final copies 896x1200 and <=2 MiB;
maximum 235111 bytes. Artifact 16526351464 SHA256
d1945f219d896a2a9848e53bac8c434d5faf8e1dbf9f2fa87db03624e0e58cc8.
Independent local archive check verified all 56 input and output digests,
dimensions, single frame, unique target paths and ZIP integrity.
The 20 adapted copies require owner visual approval; enlargement cannot
recover detail, and re-encoding/ICC removal may change color slightly.
The migration preparation permits larger input only for the fixed public
source; the ordinary H11 2 MiB upload limit is unchanged. No image uploads.

Storefront now requests linked image metadata under RLS and signs paths
for 60 seconds through src/public-media.mjs; strict target origin/path/token
validation, decode-before-swap and aborted stale view requests.
Run 48792443643, commit 9634632a87f79e41c7729a17f5491af16bfa3746:
15 media-client, 5 commercial-model, 4 public-media, 5 admin-API and
14 Python validator tests passed (43 total). Public-media and admin HTTP
tests use mocks, not actual signed Storage responses or authenticated
sessions. Preview package 16525782277 SHA256
4ca9445537d16a394e90e24f74cb5af969441250fa6b3ca10550dbfa76591830.
Current next gates: create the actual authorized owner through Auth,
finish the trusted write adapter and direct policy cutover, transfer
approved assets through the Storage API (never SQL metadata insertion),
verify read-back hashes and links, test gallery, MFA and administration
in an isolated environment, then approve publication. No actual uploads,
public release, DNS or production changes in this update.
