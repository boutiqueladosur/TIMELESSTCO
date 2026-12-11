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
