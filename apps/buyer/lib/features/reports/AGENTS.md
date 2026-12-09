# features/reports

Buyer problem reports (spec `docs/specs/_root/0021-buyer-problem-reports/`).

- Entry: the warning icon on the order receipt (`activity/order_receipt_screen.dart`) picks form, details or a sheet via `receiptReportAction` in `report_logic.dart`; Profile "My reports" opens `/profile/reports`.
- Routes: `/reports/new/:orderId` (form), `/profile/reports`, `/profile/reports/:id` (read only details).
- Send flow: client makes the report uuid, uploads photos first (`<store_id>/<report_id>/<uuid>.jpg` in private `report-attachments`), then `submit_report`. The same uuid makes a retry safe.
- Data: `ReportRepository` (mock enforces the same rules as the server; Supabase calls `submit_report`, `my_reports_list`, `my_report_detail`). Tests that only show the receipt override it with `test/support/instant_report_repository.dart` to avoid the 300ms mock timer.
- Seller side: a `newReport` row in `store_notifications` opens `/store/activity/reports/:id`.
