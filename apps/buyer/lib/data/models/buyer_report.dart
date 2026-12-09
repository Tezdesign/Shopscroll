import 'store_report.dart';

/// Why a report call failed (spec 0021). Each value is the reason a database
/// function raises as the whole error message, plus [failed] for anything else
/// (no network, a bad photo). Screens turn them into words with
/// `reportFailureText`.
enum ReportFailure {
  noSession,
  notFound,
  badTitle,
  badDescription,
  badItems,
  badAttachments,
  alreadyReported,
  rateLimited,
  failed,
}

class ReportException implements Exception {
  const ReportException(this.reason);

  /// Maps the server's refusal text to a [ReportFailure].
  factory ReportException.fromMessage(String message) {
    return ReportException(switch (message) {
      'no_session' => ReportFailure.noSession,
      'not_found' => ReportFailure.notFound,
      'bad_title' => ReportFailure.badTitle,
      'bad_description' => ReportFailure.badDescription,
      'bad_items' => ReportFailure.badItems,
      'bad_attachments' => ReportFailure.badAttachments,
      'already_reported' => ReportFailure.alreadyReported,
      'rate_limited' => ReportFailure.rateLimited,
      _ => ReportFailure.failed,
    });
  }

  final ReportFailure reason;

  @override
  String toString() => 'ReportException($reason)';
}

/// One row of "My reports", from `my_reports_list` (spec 0021, AC-8).
class BuyerReport {
  const BuyerReport({
    required this.id,
    required this.reportNumber,
    required this.status,
    required this.title,
    required this.description,
    required this.storeId,
    required this.storeName,
    required this.itemCount,
    required this.orderId,
    required this.createdAt,
    required this.createdAtRaw,
    this.orderNumber,
    this.storeLogoUrl,
    this.firstItemTitle,
  });

  final String id;
  final int reportNumber;
  final StoreReportStatus status;
  final String title;
  final String description;
  final String storeId;
  final String storeName;
  final String? storeLogoUrl;
  final String? firstItemTitle;
  final int itemCount;
  final String orderId;
  final int? orderNumber;
  final DateTime createdAt;

  /// [createdAt] as the server wrote it, kept for [cursor]. A [DateTime] would
  /// drop microseconds and the paging would repeat or skip a row.
  final String createdAtRaw;

  StoreReportCursor get cursor =>
      StoreReportCursor(createdAt: createdAtRaw, id: id);

  bool get isUnsolved => status == StoreReportStatus.unsolved;

  BuyerReport copyWithStatus(StoreReportStatus status) => BuyerReport(
    id: id,
    reportNumber: reportNumber,
    status: status,
    title: title,
    description: description,
    storeId: storeId,
    storeName: storeName,
    storeLogoUrl: storeLogoUrl,
    firstItemTitle: firstItemTitle,
    itemCount: itemCount,
    orderId: orderId,
    orderNumber: orderNumber,
    createdAt: createdAt,
    createdAtRaw: createdAtRaw,
  );

  factory BuyerReport.fromJson(Map<String, dynamic> json) {
    final raw = json['createdAt'] as String;
    return BuyerReport(
      id: json['id'] as String,
      reportNumber: json['reportNumber'] as int,
      status: StoreReportStatus.values.byName(json['status'] as String),
      title: json['title'] as String,
      description: json['description'] as String,
      storeId: json['storeId'] as String,
      storeName: json['storeName'] as String,
      storeLogoUrl: json['storeLogoUrl'] as String?,
      firstItemTitle: json['firstItemTitle'] as String?,
      itemCount: json['itemCount'] as int,
      orderId: json['orderId'] as String,
      orderNumber: json['orderNumber'] as int?,
      createdAt: DateTime.parse(raw),
      createdAtRaw: raw,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'reportNumber': reportNumber,
    'status': status.name,
    'title': title,
    'description': description,
    'storeId': storeId,
    'storeName': storeName,
    'storeLogoUrl': storeLogoUrl,
    'firstItemTitle': firstItemTitle,
    'itemCount': itemCount,
    'orderId': orderId,
    'orderNumber': orderNumber,
    'createdAt': createdAtRaw,
  };
}

/// One report opened in full, from `my_report_detail` (spec 0021, AC-9).
class BuyerReportDetail {
  const BuyerReportDetail({
    required this.report,
    required this.items,
    required this.attachmentPaths,
    this.resolvedAt,
    this.purchasedAt,
  });

  final BuyerReport report;
  final List<StoreReportItem> items;

  /// Paths in the `report-attachments` bucket, turned into signed links by
  /// [ReportRepository.photoUrls].
  final List<String> attachmentPaths;
  final DateTime? resolvedAt;
  final DateTime? purchasedAt;
}

/// What `submit_report` answers.
class SubmittedReport {
  const SubmittedReport({
    required this.id,
    required this.reportNumber,
    required this.createdAt,
  });

  final String id;
  final int reportNumber;
  final DateTime createdAt;
}
