import 'dart:typed_data';

import 'package:marketplace_app/data/models/buyer_report.dart';
import 'package:marketplace_app/data/models/store_report.dart';
import 'package:marketplace_app/data/repositories/report_repository.dart';

/// A report repository that answers at once with the reports it is given, so a
/// widget test of a screen that only looks reports up (the order receipt)
/// leaves no pending timer behind. It keeps nothing else.
class InstantReportRepository implements ReportRepository {
  InstantReportRepository([this.reports = const []]);

  final List<BuyerReport> reports;

  @override
  Future<List<BuyerReport>> list({
    String? orderId,
    StoreReportStatus? status,
    int limit = 20,
    StoreReportCursor? after,
  }) async => [
    for (final report in reports)
      if (orderId == null || report.orderId == orderId) report,
  ];

  @override
  Future<SubmittedReport> submit({
    required String reportId,
    required String orderId,
    required String storeId,
    required String title,
    required String description,
    required List<String> orderItemIds,
    List<String> attachmentPaths = const [],
  }) => throw UnimplementedError();

  @override
  Future<BuyerReportDetail> detail(String reportId) =>
      throw UnimplementedError();

  @override
  Future<String> uploadPhoto({
    required String storeId,
    required String reportId,
    required Uint8List bytes,
  }) => throw UnimplementedError();

  @override
  Future<List<String>> photoUrls(List<String> paths) async => const [];
}
