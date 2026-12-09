# 0021. Buyer problem reports

**Date**: 2026-12-05
**Status**: In Progress

## Summary

A buyer can report a problem on an order they placed. They start from the warning icon on the order receipt, pick the store and the products, write a title and a description, add up to 6 photos, and send. The seller then sees the report in the Reports tab that already exists, and gets a notice. The buyer follows the status (Unsolved or Resolved) in "My reports" on the Profile tab. The tables and the seller screens were built in spec 0018, so this spec adds the missing buyer half: one creating function, two read functions, the photo upload rules, a small notices table, and the buyer screens.

## Requirements

**User stories**:
- As a buyer, I want to report a problem with something I ordered, with photos, so that the store knows what went wrong.
- As a buyer, I want to see the reports I sent and whether the store solved them, so that I do not have to ask again.
- As a seller, I want to be told when a customer reports a problem on my order, so that I can open it and resolve it.

**Acceptance criteria** (the contract, each one is independently checkable):
- **AC-1** (entry): The warning icon at the top right of the order receipt (`/activity/orders/:id`) becomes a real button for a signed in buyer. If the buyer has no unsolved report on that order, it opens the Report a problem form for that order. If the order has one or more reports of this buyer and exactly one store, a tap opens the newest report's details. If the order has two stores and any report, a tap opens a small sheet listing this order's reports, with a "New report" button only while a store without an unsolved report remains. An order whose lines have no store (the product was deleted) shows the icon disabled with the hint "This order can't be reported".
- **AC-2** (form): The form is one scrolling page with, in order: a store picker (shown only when the order has two or more stores), a checklist of that store's products from the order, a Title field (1 to 120 characters), a Description field (1 to 2000 characters, with a live counter), a photo grid, and a full width Send button. Send stays disabled until the title and description have text after trimming spaces and at least one product is ticked. Typed text stays while the buyer changes the store or adds photos.
- **AC-3** (store and products): With a single store, no picker is shown and that store is used. With several, the picker lists the stores of this order by name and logo, and picking one replaces the checklist with that store's lines and clears the ticks. Only lines that have a store can be ticked.
- **AC-4** (photos): The buyer can add up to 6 photos from the gallery or the camera through the existing `photoPickerProvider`. Only JPEG and PNG, each at most 5 MB (the bucket's own limits). A wrong type or size shows "This photo can't be used" and is not added. A tap on a photo removes it before sending. The photos stay as a thumbnail grid.
- **AC-5** (send, uploads first): Send uploads every photo to `report-attachments` at `<store id>/<report id>/<file>`, where the report id is a uuid the app made when the form opened, and only after every upload worked calls `submit_report` once. If a photo fails, the report is not created, the failed photo shows an error with Retry, and a retry skips files already uploaded. A failed `submit_report` keeps the whole form and shows the message for its reason. Sending again with the same report id returns the stored report, never a second one.
- **AC-6** (after send): On success the app goes back to the receipt and a snack bar says "Report sent". The new report is the first row of My reports as Unsolved, and the receipt icon now opens that report (AC-1).
- **AC-7** (server rules): `submit_report` refuses with its reason as the whole error message: `no_session` (no session or an anonymous session), `not_found` (the order is not the caller's, or the store has no part in it), `bad_title`, `bad_description`, `bad_items` (none chosen, or a line that is not in this order and store), `bad_attachments` (more than 6, a wrong path, or a file that is not uploaded), `already_reported` (the caller already has an unsolved report for this order and store), `rate_limited` (more than 5 new reports in the last hour). A repeat call with the same report id returns the stored report before the rate limit and the duplicate check run.
- **AC-8** (My reports list): The Profile row "My reports" opens `/profile/reports`, a list of the buyer's reports, newest first, 20 at a time with a keyset on `(created_at, id)`. Each card shows `#R-` and the 4 digit number, the date (like `May 15, 2025`), the Unsolved or Resolved badge, the title, the store name, the first product with "and N more", and the description (3 lines at most). The row stays hidden in the store area, as it is today. Loading, "Couldn't load your reports" with Try again, and "No reports yet" are shown.
- **AC-9** (My report details): A card opens `/profile/reports/:id` (read only): number, date, badge, title, the store (name and logo), the products (photo, title, order number, purchase date), the description, and the photos as thumbnails through signed links valid for one hour, tapping one shows it full size. A resolved report also shows "Resolved on <date>". The buyer cannot edit, delete or withdraw a report.
- **AC-10** (seller sees it): A report made by AC-5 appears in the seller's existing Reports tab and details page without any seller side change: the totals, the Unresolved count, the list card and `store_report_detail` (with its attachments through the seller's existing read policy) all include it. A seller sees only reports of their own store.
- **AC-11** (seller notice): `submit_report` writes one `store_notifications` row of type `newReport` for that store, with the title "New report", a body like `#R-0007 · <report title>`, and the report id as `resource_id`. The seller's Notifications screen (`/store/notifications`) reads real rows for this type on both tabs (All and Alerts), shows unread rows with the existing style, and "Mark all as read" and the unread dot work on them. A tap opens `/store/activity/reports/:id`. Order and stock notices stay on mock data until their own specs.
- **AC-12** (isolation and privacy): A buyer reads only their own reports. No function returns `reporter_id` to a seller, and none returns another buyer's data. `reports`, `report_items` and `store_notifications` stay closed to every client (no direct select, insert, update or delete). A report id of another buyer gives `not_found`. A seller calling a buyer function, or a buyer calling a seller function, gets `no_session`, `not_found` or `not_seller` as the existing functions do, and an anonymous session gets `no_session`.
- **AC-13** (storage rules): A signed in, non anonymous buyer can upload to `report-attachments` only into `<store id>/<uuid>/` where that store sold in one of the buyer's orders, with no overwrite and no update policy. A buyer can read a file only when it is listed in one of their own reports. The seller read policy from `0017` is unchanged.
- **AC-14** (mock parity): With no Supabase config the same flow works on the mock backend (a seeded order, an in memory report list, a mock photo upload), so the screens and tests run without a server, like the other buyer features.
- **AC-15** (scope guard): Nothing in this spec lets a buyer edit, delete or withdraw a report, lets a seller change a report beyond the existing Resolve, notifies the buyer, creates a report without an order, reports a store from the Store Page, reports a chat message, sets the `returned` order status, or fills the Returned Orders card.

## Decision

**Chosen option**: Option 1: Reuse the 0017 tables and add buyer functions, a small notices table and upload policies.

Add a new migration `0023_buyer_reports.sql` with `submit_report`, `my_reports_list`, `my_report_detail`, a partial unique index, the `store_notifications` table with its three seller functions, and the storage policies. Build the buyer screens on the existing photo picker, receipt screen and Profile row, behind the mock and Supabase repository pattern.

**Implementation skills**: `supabase` (`supabase/agent-skills`, `.agents/skills/supabase/`) · `supabase-postgres-best-practices` (`supabase/agent-skills`, `.agents/skills/supabase-postgres-best-practices/`)

## Rationale

Reasoning and options: see [rationale.md](rationale.md).

## Feature design

**Data model sketch**:

| Table | Columns | Rules |
|---|---|---|
| `reports` (exists, `0017`, unchanged columns) | `id`, `report_number`, `order_id`, `store_id`, `reporter_id`, `title`, `description`, `attachment_paths`, `status`, `created_at`, `resolved_at` | **New** partial unique index on `(order_id, store_id, reporter_id)` where `status = 'unsolved'`. **New** index on `(reporter_id, created_at desc, id desc)` |
| `report_items` (exists, `0017`) | `report_id`, `order_item_id`, `order_id`, `store_id` | No change. The foreign keys already force each item to belong to the report's order and store |
| `store_notifications` (**new**) | `id uuid` pk, `store_id text`, `type text` check in (`newReport`), `title text`, `body text`, `resource_id uuid` null, `is_read boolean` default false, `created_at timestamptz` default now() | `resource_id` references `reports (id)` on delete cascade. Index on `(store_id, created_at desc, id desc)`. Row level security on, `revoke all` from `anon` and `authenticated` |
| `report-attachments` bucket (exists) | Object path `<store id>/<report id>/<file>`, private, 5 MB, JPEG and PNG | **New** insert policy and **new** buyer select policy (see Security model) |

The `type` check lists only `newReport` now. The seller app type `StoreNotificationType` also has `newOrder` and `stockAlert`, which a later migration adds to the check when those features are built.

**State transitions**: `reports.status`: `unsolved` to `resolved` only, through the existing `resolve_report`. No way back. A buyer cannot change it.

**API surface** (all `security definer`, `search_path = ''`, execute revoked from `public` and `anon`, granted to `authenticated`, the refusal is the whole error message):

| Function | Key inputs | Key outputs | Auth | Key errors |
|---|---|---|---|---|
| `submit_report` | `p_report_id uuid` (req, made by the app), `p_order_id uuid` (req), `p_store_id text` (req), `p_title text` (req), `p_description text` (req), `p_order_item_ids uuid[]` (req), `p_attachment_paths text[]` (opt) | `id`, `report_number`, `status`, `created_at` | buyer, not anonymous | `no_session`, `not_found`, `bad_title`, `bad_description`, `bad_items`, `bad_attachments`, `already_reported`, `rate_limited` |
| `my_reports_list` | `p_order_id uuid` (opt), `p_status text` (opt, `unsolved` or `resolved`), `p_limit int`, `p_cursor_created_at text`, `p_cursor_id uuid` | rows of `id`, `report_number`, `created_at`, `status`, `title`, `description`, `store_id`, `store_name`, `store_logo_url`, `first_item_title`, `item_count`, `order_id`, `order_number` | buyer | `no_session`, `bad_status`, `bad_cursor` |
| `my_report_detail` | `p_report_id uuid` (req) | the list fields plus `resolved_at`, `items` (title, photo, order number, purchase date) and `attachment_paths` | buyer | `no_session`, `not_found` |
| `store_notifications_list` | `p_alerts_only boolean`, `p_limit`, `p_cursor_created_at text`, `p_cursor_id uuid` | rows of `id`, `type`, `title`, `body`, `is_read`, `created_at` (raw string), `resource_id` | seller | `not_seller`, `bad_cursor` |
| `store_notifications_unread_count` | none | integer | seller | `not_seller` |
| `store_notifications_mark_all_read` | none | rows changed | seller | `not_seller` |

Sorting and paging follow the 0018 rules: `created_at desc` then id desc, cursor sent back as the raw string the function returned, never through a Dart `DateTime`, a cursor with one part is refused with `bad_cursor`. The Alerts tab asks with `p_alerts_only = true`, which means `type in ('newReport', 'stockAlert')` (so today only reports).

**`submit_report` order of checks**: (1) session and not anonymous, else `no_session`. (2) A report with `p_report_id` already stored for this caller returns it unchanged. (3) Order owned by the caller and `(order_id, store_id)` in `store_orders`, else `not_found`. (4) Title and description trimmed, lengths checked. (5) At least one item and every item a line of this order and store, else `bad_items`. (6) At most 6 paths, each exactly `<p_store_id>/<p_report_id>/<file>`, no `..`, each present in `storage.objects` of the bucket, else `bad_attachments`. (7) Rate limit: 5 or more reports by this caller in the last hour gives `rate_limited`. (8) Insert `reports` and `report_items`, and catch the unique violation of the partial index as `already_reported`. (9) Insert the `store_notifications` row. All in one transaction.

**Key invariants**:
- A report always points at a store that sold in its order, and its items are lines of that order and store (foreign keys from `0017`).
- At most one `unsolved` report per `(order_id, store_id, reporter_id)` (partial unique index).
- `store_notifications.resource_id` is a report that exists (foreign key, cascade).
- No function returns `reports.reporter_id`.

**Security model**:
- Buyer functions read `auth.jwt() ->> 'sub'` and refuse anonymous sessions (`is_anonymous`), the same gate as chat.
- The three tables are closed to clients. Sellers reach notices only through the seller functions (`require_seller()`).
- Storage insert (new): `bucket_id = 'report-attachments'`, caller not anonymous, folder 1 is a store that sold in an order of the caller (`exists` over `store_orders` join `orders` where `orders.user_id = sub`), folder 2 is a uuid. No update and no delete policy, so a file never changes.
- Storage select (new): a buyer reads a file when its name is in `attachment_paths` of a report whose `reporter_id` is their id. The seller policy from `0017` stays.
- Personal data: the report text and photos are customer content shown to the store the buyer ordered from. No new compliance scope beyond the project's existing order data.

**Configuration required**: none. No new environment variables, secrets or Edge Functions.

**Critical test scenarios**:
- Happy path: a buyer with an order from one store ticks a line, writes a title and description, adds a photo, sends, sees "Report sent", opens My reports, opens the details with the photo, and the seller sees the same report in Reports and in Notifications, verifies **AC-1, AC-2, AC-5, AC-6, AC-8, AC-9, AC-10, AC-11**.
- Two store order: the picker shows both stores, picking one swaps the checklist, one report is sent for that store only, and the icon then offers the list sheet and "New report" for the other store, verifies **AC-1, AC-3**.
- Failure: one photo upload fails, no report exists, Retry uploads only the failed file and then sends, verifies **AC-5**. A repeat `submit_report` with the same id returns one report, verifies **AC-5, AC-7**.
- Rules: a second unsolved report for the same order and store gives `already_reported`, the 6th report in an hour gives `rate_limited` (5 are allowed), a line of another order gives `bad_items`, 7 paths give `bad_attachments`, verifies **AC-7**.
- Auth and permission: an anonymous session gets `no_session`, buyer B reading buyer A's report gets `not_found`, a seller calling `my_reports_list` gets no rows of others, a direct select on `reports`, `report_items` and `store_notifications` fails, buyer B cannot upload under a store they never bought from, buyer B cannot read buyer A's photo, verifies **AC-7, AC-12, AC-13**.
- Seller isolation: seller B cannot see seller A's notice or report, `Mark all as read` changes only the caller's rows, verifies **AC-10, AC-11, AC-12**.
- Mock parity: the same flow in a widget test with no Supabase config, verifies **AC-14**.

## Build plan

The project records no build approach, so this plan assumes Tracer Bullet: a thin working report first, then photos, then the read screens, then the seller notice.

1. Migration `0023_buyer_reports.sql` and `supabase/checks/buyer_reports.sql` (one NOTICE per check, ends with rollback): partial unique index, My reports index, `store_notifications` with its three seller functions, `submit_report`, `my_reports_list`, `my_report_detail`, and the storage insert and select policies. Run on a test or branch project first, satisfies **AC-7, AC-10, AC-11, AC-12, AC-13**
2. Models and repository: `BuyerReport`, `ReportItem`, `ReportFailure` and a `reportFailureText` mapper in `lib/data/models`, a `ReportRepository` interface with a mock and a Supabase version (`submit`, `list`, `detail`, `uploadPhoto`, `signedPhotoUrl`), the providers (`myReportsProvider`, `myReportDetailProvider`, `orderReportsProvider`) and the wiring in `repository_providers.dart` and `main.dart`, satisfies **AC-8, AC-9, AC-14**
3. Tracer slice, text only: the Report a problem screen (store picker, product checklist, title, description, Send), the receipt icon opening it (AC-1 first case), success snack bar and the return to the receipt, on mock and on Supabase, satisfies **AC-1, AC-2, AC-3, AC-6, AC-7, AC-14**
4. Photos: the photo grid on the form (add, remove, validate), the upload step with per file Retry and the "never create the report until every upload worked" rule, satisfies **AC-4, AC-5**
5. My reports: the list screen and details screen, the Profile row replacing Coming soon (hidden in the store area), the receipt icon rules for an order with a report and the two store sheet, satisfies **AC-1, AC-8, AC-9**
6. Seller notices: `SupabaseStoreNotificationRepository` for the real rows of type `newReport` next to the mock one, `main.dart` wiring, the tap opening `/store/activity/reports/:id`, satisfies **AC-11**
7. Tests: unit tests for the logic and mapper, widget tests for the form, My reports and receipt icon with the mock, repository tests, the SQL checks from task 1 pass on the test project, then run on the live project, satisfies **AC-1 to AC-15**
8. Docs: update `supabase/AGENTS.md` (migration `0023`, the new checks file), `apps/buyer/lib/features/profile/AGENTS.md` (My reports row now real), a new `apps/buyer/lib/features/reports/AGENTS.md` and the root `AGENTS.md` context list, and tick scope feature 29, satisfies **AC-15**

## Consequences

**Positive**:
- The Reports tab, the Unresolved card and the report details page finally show real data.
- The photo and idempotency patterns are the ones chat already uses, so the build has few new ideas.
- The seller Notifications screen gets its first real source, which later order and stock notices can reuse.

**Negative / tradeoffs**:
- A buyer who abandons the form after uploading leaves orphan files in `report-attachments`. They are private and small, and a cleanup job is a follow up.
- The `store_notifications` table starts with one type, so the screen is half real and half mock until the order and stock features land.
- A buyer cannot withdraw or edit a mistaken report, they can only wait for the seller to resolve it.
- An order whose product was deleted has lines with no store and cannot be reported.

**Neutral**:
- Migration `0023` adds a function and policies only, plus one table and two indexes, so nothing existing changes. Rollback drops them.
- The Returned Orders card still counts store orders with status `returned`, which stays 0 until a seller order status spec exists.

## Follow-up

- [ ] Clean up orphan files in `report-attachments` (uploaded but never attached to a report), for example a scheduled job after 24 hours.
- [ ] Notify the buyer when a report is resolved (a buyer notifications feature does not exist yet).
- [ ] Let the buyer withdraw an unsolved report, if support asks for it.
- [ ] Add `newOrder` and `stockAlert` to the `store_notifications` type check when those notices are built.
- [ ] Report a store without an order, and report a chat message to an admin (scope for chat lists it), both need a different table or an admin view.
- [ ] A report type column, if the Returned Orders card should later count return requests (open item from spec 0018).
- [ ] `supabase/AGENTS.md` and the profile `AGENTS.md` need the lines in build task 8, and the Figma file has no frames for these buyer screens, so a design pass can follow the first build.
