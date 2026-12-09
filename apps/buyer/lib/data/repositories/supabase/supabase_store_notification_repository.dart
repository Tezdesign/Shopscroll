import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/store_notification.dart';
import '../store_notification_repository.dart';

/// The seller's Notifications feed through database functions (spec 0021,
/// migration `0023_buyer_reports.sql`). Only `newReport` rows exist on the
/// server today, so with Supabase on the screen shows report notices only.
/// Order and stock notices come with their own specs.
class SupabaseStoreNotificationRepository
    implements StoreNotificationRepository {
  SupabaseStoreNotificationRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<StoreNotification>> list({
    bool onlyAlerts = false,
    int limit = 20,
    String? afterCreatedAt,
    String? afterId,
  }) async {
    final rows = await _client.rpc<List<dynamic>>(
      'store_notifications_list',
      params: {
        'p_alerts_only': onlyAlerts,
        'p_limit': limit,
        'p_cursor_created_at': ?afterCreatedAt,
        'p_cursor_id': ?afterId,
      },
    );
    return [
      for (final row in rows)
        StoreNotification.fromJson({
          'id': (row as Map<String, dynamic>)['id'],
          'type': row['type'],
          'title': row['title'],
          'body': row['body'],
          'isRead': row['is_read'],
          'createdAt': row['created_at'],
          'resourceId': row['resource_id'],
        }),
    ];
  }

  @override
  Future<int> unreadCount() async {
    final count = await _client.rpc<dynamic>('store_notifications_unread_count');
    return (count as num).toInt();
  }

  @override
  Future<void> markAllRead() async {
    await _client.rpc<dynamic>('store_notifications_mark_all_read');
  }
}
