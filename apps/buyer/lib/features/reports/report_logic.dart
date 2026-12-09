import '../../data/models/buyer_report.dart';
import '../../data/models/cart_item.dart';
import '../../data/models/order.dart';

/// Plain Dart rules for buyer problem reports (spec 0021), with no Flutter
/// code so they are easy to test.

const maxReportPhotos = 6;
const maxReportTitle = 120;
const maxReportDescription = 2000;

/// One store that sold in an order.
class ReportStore {
  const ReportStore({required this.id, required this.name});

  final String id;
  final String name;
}

/// The stores of [order] a buyer can report to, in the order they first
/// appear. A line whose product is gone has no store and is left out (AC-1).
List<ReportStore> reportStoresOf(Order order) {
  final seen = <String>{};
  final stores = <ReportStore>[];
  for (final item in order.items) {
    final id = item.product.storeId;
    if (id.isEmpty || !seen.add(id)) continue;
    stores.add(ReportStore(id: id, name: item.product.storeName));
  }
  return stores;
}

/// The lines of [order] sold by [storeId], the ones that can be ticked.
List<CartItem> reportLinesOf(Order order, String storeId) => [
  for (final item in order.items)
    if (item.product.storeId == storeId) item,
];

/// Whether Send is enabled (AC-2): text in both fields after trimming, at least
/// one product ticked, and no send running.
bool canSendReport({
  required String title,
  required String description,
  required int selectedCount,
  bool sending = false,
}) {
  return !sending &&
      title.trim().isNotEmpty &&
      title.trim().length <= maxReportTitle &&
      description.trim().isNotEmpty &&
      description.trim().length <= maxReportDescription &&
      selectedCount > 0;
}

/// What the warning icon on the receipt does (AC-1).
enum ReceiptReportAction {
  /// Nothing can be reported: the order has no store, or the data is loading.
  disabled,

  /// Open the Report a problem form.
  openForm,

  /// Open the details of the one unsolved report.
  openDetails,

  /// Open the sheet listing this order's reports.
  openList,
}

ReceiptReportAction receiptReportAction({
  required List<ReportStore> stores,
  required List<BuyerReport> reports,
}) {
  if (stores.isEmpty) return ReceiptReportAction.disabled;
  final unsolved = reports.where((report) => report.isUnsolved).toList();
  if (unsolved.isEmpty) return ReceiptReportAction.openForm;
  return stores.length == 1
      ? ReceiptReportAction.openDetails
      : ReceiptReportAction.openList;
}

/// The stores of an order with no unsolved report yet, so a new one is allowed.
List<ReportStore> storesOpenForReport({
  required List<ReportStore> stores,
  required List<BuyerReport> reports,
}) {
  final busy = {
    for (final report in reports)
      if (report.isUnsolved) report.storeId,
  };
  return [
    for (final store in stores)
      if (!busy.contains(store.id)) store,
  ];
}

/// The words for a failed report call (AC-5, AC-7).
String reportFailureText(ReportFailure failure) {
  return switch (failure) {
    ReportFailure.noSession => 'Log in to report a problem.',
    ReportFailure.notFound => "We couldn't find this order.",
    ReportFailure.badTitle => 'Write a short title (up to $maxReportTitle characters).',
    ReportFailure.badDescription =>
      'Describe the problem (up to $maxReportDescription characters).',
    ReportFailure.badItems => 'Pick at least one product from this order.',
    ReportFailure.badAttachments => "A photo couldn't be uploaded. Try again.",
    ReportFailure.alreadyReported =>
      'You already have an open report for this store on this order.',
    ReportFailure.rateLimited =>
      "You've sent a lot of reports. Try again in a while.",
    ReportFailure.failed => "Couldn't send your report. Try again.",
  };
}
