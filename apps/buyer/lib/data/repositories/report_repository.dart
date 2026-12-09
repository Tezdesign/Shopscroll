import 'dart:typed_data';

import '../models/buyer_report.dart';
import '../models/store_report.dart';

/// The buyer's problem reports (spec 0021). One implementation keeps reports
/// in memory, the other calls the database. Swapped via
/// [reportRepositoryProvider] in repository_providers.dart. Every failure is a
/// [ReportException].
abstract class ReportRepository {
  /// Creates one report, as if sent to `POST /reports`. Sending the same
  /// [reportId] again returns the stored report, never a second one. The
  /// photos must already be uploaded with [uploadPhoto] and their paths given.
  Future<SubmittedReport> submit({
    required String reportId,
    required String orderId,
    required String storeId,
    required String title,
    required String description,
    required List<String> orderItemIds,
    List<String> attachmentPaths = const [],
  });

  /// The buyer's own reports, newest first, as if fetched from
  /// `GET /reports`. [orderId] limits it to one order, [after] pages on.
  Future<List<BuyerReport>> list({
    String? orderId,
    StoreReportStatus? status,
    int limit = 20,
    StoreReportCursor? after,
  });

  /// As if fetched from `GET /reports/:id`.
  Future<BuyerReportDetail> detail(String reportId);

  /// Stores one JPEG at `<storeId>/<reportId>/<new name>.jpg` and returns its
  /// path. A new name every time, so a retry never overwrites a file.
  Future<String> uploadPhoto({
    required String storeId,
    required String reportId,
    required Uint8List bytes,
  });

  /// Signed links valid for one hour. A path with no file is left out.
  Future<List<String>> photoUrls(List<String> paths);
}
