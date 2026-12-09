import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/data/mock/mock_orders.dart';
import 'package:marketplace_app/data/models/buyer_report.dart';
import 'package:marketplace_app/data/models/store_report.dart';
import 'package:marketplace_app/data/repositories/mock/mock_order_repository.dart';
import 'package:marketplace_app/data/repositories/mock/mock_report_repository.dart';
import 'package:marketplace_app/features/reports/report_logic.dart';

void main() {
  final order = mockOrders.first;
  final stores = reportStoresOf(order);
  final storeId = stores.first.id;
  final lines = reportLinesOf(order, storeId);

  Future<SubmittedReport> send(MockReportRepository repo, String id,
          {String title = 'Broken', List<String>? items, int photos = 0}) =>
      repo.submit(
        reportId: id,
        orderId: order.id,
        storeId: storeId,
        title: title,
        description: 'It arrived broken',
        orderItemIds: items ?? [lines.first.id],
        attachmentPaths: List.filled(photos, 'p'),
      );

  Future<ReportFailure> failure(Future<Object?> call) async {
    try {
      await call;
    } on ReportException catch (e) {
      return e.reason;
    }
    fail('expected a ReportException');
  }

  group('report_logic', () {
    test('Send needs both texts and one product', () {
      bool can(String t, String d, int n) =>
          canSendReport(title: t, description: d, selectedCount: n);
      expect(can('a', 'b', 1), isTrue);
      expect(can(' ', 'b', 1), isFalse);
      expect(can('a', '', 1), isFalse);
      expect(can('a', 'b', 0), isFalse);
      expect(can('a' * 121, 'b', 1), isFalse);
    });

    test('receipt icon action follows unsolved reports', () {
      expect(receiptReportAction(stores: const [], reports: const []),
          ReceiptReportAction.disabled);
      expect(receiptReportAction(stores: stores, reports: const []),
          ReceiptReportAction.openForm);
    });
  });

  group('MockReportRepository', () {
    test('submit, list, detail, duplicate and resolve', () async {
      final repo = MockReportRepository(MockOrderRepository());
      final first = await send(repo, 'r1');
      expect((await send(repo, 'r1')).id, first.id); // idempotent
      expect(await failure(send(repo, 'r2')), ReportFailure.alreadyReported);
      expect(await failure(send(repo, 'r3', title: ' ')), ReportFailure.badTitle);
      expect(await failure(send(repo, 'r4', items: ['x'])), ReportFailure.badItems);
      expect(await failure(send(repo, 'r5', photos: 7)),
          ReportFailure.badAttachments);

      final unsolved = await repo.list(status: StoreReportStatus.unsolved);
      expect(unsolved.single.id, 'r1');
      expect((await repo.detail('r1')).items, isNotEmpty);

      repo.resolve('r1');
      expect(await repo.list(status: StoreReportStatus.unsolved), isEmpty);
      await send(repo, 'r6'); // allowed again once solved
    });
  });
}
