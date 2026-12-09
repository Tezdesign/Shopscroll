# 0021. Buyer problem reports: rationale

## Context

Spec 0018 built the seller half of reports: the `reports` and `report_items` tables, the private `report-attachments` bucket, and the seller functions that list, open and resolve them. It left the buyer half out on purpose (its AC-17), so the Reports tab shows nothing in production. Today the report icon on the order receipt is drawn but does nothing, and the "My reports" row on the Profile tab opens a Coming soon page. Without the buyer side, a customer with a problem can only use chat.

The forces that shaped the design:
- The tables are fixed. A report belongs to one order and one store, has a title (1 to 120) and a description (1 to 2000), up to 6 attachment paths, and its items are lines of that order and store. The buyer's account id is private and no function may return it.
- Clients cannot touch these tables. All writes and reads go through `security definer` functions, as in every recent migration.
- Order status cannot change yet (a seller status feature is unspecced), so a rule such as "only delivered orders" would block every report.
- The seller Notifications screen only reads mock data. The app has a `newReport` notice type waiting for a source, and the user wants the seller told when a report arrives.
- There are no Figma frames for the buyer form. The Profile frame only draws the My reports row.
- The project has a Supabase and Clerk stack, a mock and Supabase repository pattern, and chat code that already solves photo upload, retry and idempotent sends.

If nothing is decided, the seller tools stay empty and a buyer has no formal way to raise a problem.

## Options considered

### Option 1: Reuse the 0017 tables and add buyer functions, a small notices table and upload policies

Add one migration with `submit_report`, two read functions for the buyer, a small `store_notifications` table written by the submit function, and storage policies for uploads and reads. The client uploads photos first, then calls the function.

**Pros**:
- No change to the tables the seller screens already read, so the seller side works the day the first report exists.
- Matches the repo pattern (closed tables, definer functions, refusals as the whole message) and chat's upload then send flow.
- The notices table gives the seller screen a real source with a small build.

**Cons**:
- Uploads happen before the report exists, so abandoned forms leave orphan files.
- A new table and three seller functions make the migration larger than a plain submit function.

### Option 2: Submit through the function only, with photos sent as bytes inside the call

The client sends the photo bytes to a function, which stores them and creates the report in one step.

**Pros**:
- No orphan files and no partial state: either everything is stored or nothing.

**Cons**:
- Postgres functions cannot write to Storage, so this needs an Edge Function, a new deploy step and secrets, none of which the buyer app uses for uploads today.
- Large request bodies with up to 6 photos fail more often on a weak phone connection and cannot retry one file.

### Option 3: Open a select and insert policy on `reports` and let the client write directly

Give buyers row level security on `reports` and `report_items`.

**Pros**:
- Least server code to write.

**Cons**:
- It opens a table that was closed on purpose, would expose `store_id` rules and the seller's side of the row to the buyer, and loses the checks (rate limit, one unsolved report, items belong to the order) that the function centralises.
- It breaks the convention in `supabase/AGENTS.md` and the privacy rule on `reporter_id`.

## Rationale

Option 1 fits the forces best. The 0017 tables are already designed to be written by a "later buyer feature through its own function", so reusing them leaves every seller screen untouched, and a function is the only place where the rate limit, the one unsolved report rule and the item checks can live together. Option 2 would add an Edge Function and a deploy step for a problem (orphan files) that a cleanup job solves later at lower cost, and uploading file by file is the pattern chat already proved on weak connections. Option 3 trades a few lines of server code for a weaker privacy position and was dropped.

The engineer's answers set these points: any order can be reported (order status never changes today), a report points at one store and one or more of its lines, there is one unsolved report at a time per order and store, the form has a title, a description and up to 6 photos, My reports is a read only list with details, and the seller is told through a small `store_notifications` table. Decisions I made as the architect: the notices table starts with the `newReport` type only (the other two types have no producers yet, and a check constraint is cheap to widen), the photo path is `<store id>/<report id>/<file>` because the seller read policy from `0017` already expects the store as the first folder, the rate limit is 5 reports per hour (the same style as chat, high enough for a real buyer, low enough to stop spam), and the form is one scrolling page rather than a wizard because it has five fields. The runner up for the storage path was a buyer owned staging folder with a copy step, which was rejected because moving files needs an Edge Function.

## Design notes

- The report id is made on the phone when the form opens. It names the storage folder and makes sending safe to retry, the same idea as the chat message id.
- The receipt icon uses `my_reports_list` filtered by order, so no new function is needed for the AC-1 branching.
- `StoreNotification.createdAtRaw` already keeps the server string for keyset paging, so the Supabase repository only maps columns.
