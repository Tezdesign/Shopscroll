import 'dart:typed_data';

import 'package:shopscroll_shared/models/ids.dart';

import '../../models/buyer_report.dart';
import '../../models/store_report.dart';
import '../../providers/network_delay.dart';
import '../order_repository.dart';
import '../report_repository.dart';

/// Keeps the buyer's reports in memory so the report screens run with no
/// backend (spec 0021, AC-14). It starts empty and applies the same rules as
/// `submit_report`: the order must exist, the lines must belong to the chosen
/// store of that order, one unsolved report at a time per order and store, at
/// most 5 reports an hour, and the same report id twice returns the first
/// report. The order data comes from the mock [OrderRepository].
class MockReportRepository implements ReportRepository {
  MockReportRepository(this._orders, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final OrderRepository _orders;
  final DateTime Function() _now;

  final List<_Stored> _rows = [];
  int _nextNumber = 1;

  @override
  Future<SubmittedReport> submit({
    required String reportId,
    required String orderId,
    required String storeId,
    required String title,
    required String description,
    required List<String> orderItemIds,
    List<String> attachmentPaths = const [],
  }) async {
    await Future<void>.delayed(mockNetworkDelay);
    for (final row in _rows) {
      if (row.report.id == reportId) {
        return SubmittedReport(
          id: row.report.id,
          reportNumber: row.report.reportNumber,
          createdAt: row.report.createdAt,
        );
      }
    }

    final order = await _orders.getOrderById(orderId);
    if (order == null) throw const ReportException(ReportFailure.notFound);
    final lines = [
      for (final item in order.items)
        if (item.product.storeId == storeId) item,
    ];
    if (lines.isEmpty) throw const ReportException(ReportFailure.notFound);

    final cleanTitle = title.trim();
    final cleanDescription = description.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw const ReportException(ReportFailure.badTitle);
    }
    if (cleanDescription.isEmpty || cleanDescription.length > 2000) {
      throw const ReportException(ReportFailure.badDescription);
    }

    final ids = orderItemIds.toSet();
    final chosen = [
      for (final line in lines)
        if (ids.contains(line.id)) line,
    ];
    if (ids.isEmpty || chosen.length != ids.length) {
      throw const ReportException(ReportFailure.badItems);
    }
    if (attachmentPaths.length > 6) {
      throw const ReportException(ReportFailure.badAttachments);
    }

    final now = _now();
    final lastHour = _rows.where(
      (row) => now.difference(row.report.createdAt) < const Duration(hours: 1),
    );
    if (lastHour.length >= 5) {
      throw const ReportException(ReportFailure.rateLimited);
    }
    final open = _rows.any(
      (row) =>
          row.report.orderId == orderId &&
          row.report.storeId == storeId &&
          row.report.isUnsolved,
    );
    if (open) throw const ReportException(ReportFailure.alreadyReported);

    final report = BuyerReport(
      id: reportId,
      reportNumber: _nextNumber++,
      status: StoreReportStatus.unsolved,
      title: cleanTitle,
      description: cleanDescription,
      storeId: storeId,
      storeName: chosen.first.product.storeName,
      firstItemTitle: chosen.first.product.title,
      itemCount: chosen.length,
      orderId: orderId,
      orderNumber: order.orderNumber,
      createdAt: now,
      createdAtRaw: now.toUtc().toIso8601String(),
    );
    _rows.add(
      _Stored(
        report,
        [
          for (final line in chosen)
            StoreReportItem(
              title: line.product.title,
              imageUrl: line.product.imageUrl,
            ),
        ],
        List.of(attachmentPaths),
        order.createdAt,
      ),
    );
    return SubmittedReport(
      id: report.id,
      reportNumber: report.reportNumber,
      createdAt: report.createdAt,
    );
  }

  @override
  Future<List<BuyerReport>> list({
    String? orderId,
    StoreReportStatus? status,
    int limit = 20,
    StoreReportCursor? after,
  }) async {
    await Future<void>.delayed(mockNetworkDelay);
    final sorted = [
      for (final row in _rows)
        if ((orderId == null || row.report.orderId == orderId) &&
            (status == null || row.report.status == status))
          row.report,
    ]..sort((a, b) {
      final byTime = b.createdAt.compareTo(a.createdAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
    var rest = sorted;
    if (after != null) {
      final at = DateTime.parse(after.createdAt);
      rest = [
        for (final report in sorted)
          if (report.createdAt.isBefore(at) ||
              (report.createdAt.isAtSameMomentAs(at) &&
                  report.id.compareTo(after.id) < 0))
            report,
      ];
    }
    return rest.take(limit).toList();
  }

  @override
  Future<BuyerReportDetail> detail(String reportId) async {
    await Future<void>.delayed(mockNetworkDelay);
    for (final row in _rows) {
      if (row.report.id == reportId) {
        return BuyerReportDetail(
          report: row.report,
          items: row.items,
          attachmentPaths: row.paths,
          purchasedAt: row.purchasedAt,
          resolvedAt: row.resolvedAt,
        );
      }
    }
    throw const ReportException(ReportFailure.notFound);
  }

  @override
  Future<String> uploadPhoto({
    required String storeId,
    required String reportId,
    required Uint8List bytes,
  }) async {
    await Future<void>.delayed(mockNetworkDelay);
    return '$storeId/$reportId/${newUuid()}.jpg';
  }

  @override
  Future<List<String>> photoUrls(List<String> paths) async {
    await Future<void>.delayed(mockNetworkDelay);
    return [
      for (final path in paths)
        'https://picsum.photos/seed/${path.replaceAll('/', '-')}/200/200',
    ];
  }

  /// Marks a report solved, as the seller's Resolve does on the server. Only
  /// tests and the mock seller side call it.
  void resolve(String reportId) {
    for (final row in _rows) {
      if (row.report.id == reportId) {
        row.report = row.report.copyWithStatus(StoreReportStatus.resolved);
        row.resolvedAt = _now();
      }
    }
  }
}

class _Stored {
  _Stored(this.report, this.items, this.paths, this.purchasedAt);

  BuyerReport report;
  final List<StoreReportItem> items;
  final List<String> paths;
  final DateTime purchasedAt;
  DateTime? resolvedAt;
}
