import 'dart:typed_data';

import 'package:shopscroll_shared/models/ids.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/buyer_report.dart';
import '../../models/store_report.dart';
import '../report_repository.dart';

/// The buyer's reports through database functions (spec 0021, migration
/// `0023_buyer_reports.sql`). Clients have no table access to `reports` or
/// `report_items`, and no function returns the buyer's own account id to a
/// seller. Photos go straight to the private `report-attachments` bucket.
class SupabaseReportRepository implements ReportRepository {
  SupabaseReportRepository(this._client);

  final SupabaseClient _client;

  static const _bucket = 'report-attachments';

  /// Runs a call and turns the server's refusal into a [ReportException]. The
  /// functions raise their reason as the whole message.
  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PostgrestException catch (error) {
      throw ReportException.fromMessage(error.message);
    } on ReportException {
      rethrow;
    } catch (_) {
      throw const ReportException(ReportFailure.failed);
    }
  }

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
    final rows = await _guard(
      () => _client.rpc<List<dynamic>>(
        'submit_report',
        params: {
          'p_report_id': reportId,
          'p_order_id': orderId,
          'p_store_id': storeId,
          'p_title': title,
          'p_description': description,
          'p_order_item_ids': orderItemIds,
          'p_attachment_paths': attachmentPaths,
        },
      ),
    );
    if (rows.isEmpty) throw const ReportException(ReportFailure.failed);
    final row = rows.first as Map<String, dynamic>;
    return SubmittedReport(
      id: row['id'] as String,
      reportNumber: (row['report_number'] as num).toInt(),
      createdAt: DateTime.parse(row['created_at'] as String),
    );
  }

  @override
  Future<List<BuyerReport>> list({
    String? orderId,
    StoreReportStatus? status,
    int limit = 20,
    StoreReportCursor? after,
  }) async {
    final rows = await _guard(
      () => _client.rpc<List<dynamic>>(
        'my_reports_list',
        params: {
          'p_order_id': ?orderId,
          'p_status': ?status?.name,
          'p_limit': limit,
          'p_cursor_created_at': ?after?.createdAt,
          'p_cursor_id': ?after?.id,
        },
      ),
    );
    return [for (final row in rows) _toReport(row as Map<String, dynamic>)];
  }

  BuyerReport _toReport(Map<String, dynamic> row) {
    return BuyerReport.fromJson({
      'id': row['id'],
      'reportNumber': (row['report_number'] as num).toInt(),
      'status': row['status'],
      'title': row['title'],
      'description': row['description'],
      'storeId': row['store_id'],
      'storeName': row['store_name'],
      'storeLogoUrl': row['store_logo_url'],
      'firstItemTitle': row['first_item_title'],
      'itemCount': (row['item_count'] as num?)?.toInt() ?? 0,
      'orderId': row['order_id'],
      'orderNumber': (row['order_number'] as num?)?.toInt(),
      'createdAt': row['created_at'],
    });
  }

  @override
  Future<BuyerReportDetail> detail(String reportId) async {
    final rows = await _guard(
      () => _client.rpc<List<dynamic>>(
        'my_report_detail',
        params: {'p_report_id': reportId},
      ),
    );
    if (rows.isEmpty) throw const ReportException(ReportFailure.notFound);
    final row = rows.first as Map<String, dynamic>;
    final items = [
      for (final item in row['items'] as List<dynamic>)
        StoreReportItem(
          title: (item as Map<String, dynamic>)['title'] as String,
          imageUrl: item['image_url'] as String?,
        ),
    ];
    final resolved = row['resolved_at'] as String?;
    final purchased = row['purchased_at'] as String?;
    return BuyerReportDetail(
      report: _toReport({
        ...row,
        'first_item_title': items.isEmpty ? null : items.first.title,
        'item_count': items.length,
      }),
      items: items,
      attachmentPaths: [
        for (final path in row['attachment_paths'] as List<dynamic>)
          path as String,
      ],
      resolvedAt: resolved == null ? null : DateTime.parse(resolved),
      purchasedAt: purchased == null ? null : DateTime.parse(purchased),
    );
  }

  @override
  Future<String> uploadPhoto({
    required String storeId,
    required String reportId,
    required Uint8List bytes,
  }) async {
    // A new random name every time: nobody can overwrite a file, and a retry
    // after a lost answer simply adds one more file.
    final path = '$storeId/$reportId/${newUuid()}.jpg';
    try {
      await _client.storage
          .from(_bucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              upsert: false,
            ),
          );
      return path;
    } catch (_) {
      throw const ReportException(ReportFailure.badAttachments);
    }
  }

  @override
  Future<List<String>> photoUrls(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final results = await _client.storage
        .from(_bucket)
        .createSignedUrlsResult(paths, 3600);
    return [
      for (final result in results.whereType<SignedUrlSuccess>())
        result.signedUrl,
    ];
  }
}
