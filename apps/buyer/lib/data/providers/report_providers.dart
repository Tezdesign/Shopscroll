import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/buyer_report.dart';
import '../repositories/repository_providers.dart';

const _pageSize = 20;

/// The reports loaded so far on My reports and whether more follow.
class MyReportsState {
  const MyReportsState({
    required this.rows,
    required this.hasMore,
    this.loadingMore = false,
    this.loadMoreFailed = false,
  });

  final List<BuyerReport> rows;
  final bool hasMore;
  final bool loadingMore;
  final bool loadMoreFailed;
}

/// The buyer's reports, newest first, 20 at a time (spec 0021, AC-8), as if
/// fetched from `GET /reports`. No automatic retry.
final myReportsProvider =
    AsyncNotifierProvider.autoDispose<MyReportsNotifier, MyReportsState>(
      MyReportsNotifier.new,
      retry: (retryCount, error) => null,
    );

class MyReportsNotifier extends AsyncNotifier<MyReportsState> {
  @override
  Future<MyReportsState> build() async {
    final rows = await ref
        .watch(reportRepositoryProvider)
        .list(limit: _pageSize);
    return MyReportsState(rows: rows, hasMore: rows.length == _pageSize);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null ||
        !current.hasMore ||
        current.loadingMore ||
        current.rows.isEmpty) {
      return;
    }
    state = AsyncData(
      MyReportsState(
        rows: current.rows,
        hasMore: true,
        loadingMore: true,
      ),
    );
    try {
      final rows = await ref
          .read(reportRepositoryProvider)
          .list(limit: _pageSize, after: current.rows.last.cursor);
      state = AsyncData(
        MyReportsState(
          rows: [...current.rows, ...rows],
          hasMore: rows.length == _pageSize,
        ),
      );
    } catch (_) {
      state = AsyncData(
        MyReportsState(
          rows: current.rows,
          hasMore: true,
          loadMoreFailed: true,
        ),
      );
    }
  }
}

/// One order's reports, for the receipt icon (AC-1). At most 50, an order has
/// one unsolved report per store plus the solved ones.
final orderReportsProvider = FutureProvider.autoDispose
    .family<List<BuyerReport>, String>(
      (ref, orderId) =>
          ref.watch(reportRepositoryProvider).list(orderId: orderId, limit: 50),
      retry: (retryCount, error) => null,
    );

/// One report in full, as if fetched from `GET /reports/:id` (AC-9).
final myReportDetailProvider = FutureProvider.autoDispose
    .family<BuyerReportDetail, String>(
      (ref, id) => ref.watch(reportRepositoryProvider).detail(id),
      retry: (retryCount, error) => null,
    );

/// Signed links for a report's photos. The family key is the paths joined by a
/// newline, because a list has no value equality.
final reportPhotoUrlsProvider = FutureProvider.autoDispose
    .family<List<String>, String>((ref, joinedPaths) {
      final paths = joinedPaths.isEmpty ? <String>[] : joinedPaths.split('\n');
      return ref.watch(reportRepositoryProvider).photoUrls(paths);
    }, retry: (retryCount, error) => null);
