import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cart_repository.dart';
import 'chat_repository.dart';
import 'mock/mock_cart_repository.dart';
import 'mock/mock_chat_repository.dart';
import 'mock/mock_order_repository.dart';
import 'mock/mock_product_repository.dart';
import 'mock/mock_reel_repository.dart';
import 'mock/mock_report_repository.dart';
import 'mock/mock_saved_product_repository.dart';
import 'mock/mock_seller_application_repository.dart';
import 'mock/mock_seller_product_repository.dart';
import 'mock/mock_store_activity_repository.dart';
import 'mock/mock_store_notification_repository.dart';
import 'mock/mock_store_policies_repository.dart';
import 'mock/mock_user_profile_repository.dart';
import 'order_repository.dart';
import 'product_repository.dart';
import 'reel_repository.dart';
import 'report_repository.dart';
import 'saved_product_repository.dart';
import 'seller_application_repository.dart';
import 'seller_product_repository.dart';
import 'store_activity_repository.dart';
import 'store_notification_repository.dart';
import 'store_policies_repository.dart';
import 'user_profile_repository.dart';

/// Every provider here defaults to its mock implementation, so the app,
/// its widget tests, and `flutter run` with no --dart-define all keep
/// working exactly as before with zero setup. `main.dart` overrides these
/// with the Supabase-backed implementations once it has a real session.
final productRepositoryProvider = Provider<ProductRepository>(
  (ref) => MockProductRepository(),
);

final reelRepositoryProvider = Provider<ReelRepository>(
  (ref) => MockReelRepository(),
);

final userProfileRepositoryProvider = Provider<UserProfileRepository>(
  (ref) => MockUserProfileRepository(),
);

final cartRepositoryProvider = Provider<CartRepository>(
  (ref) => MockCartRepository(),
);

final orderRepositoryProvider = Provider<OrderRepository>(
  (ref) => MockOrderRepository(cart: ref.watch(cartRepositoryProvider)),
);

final savedProductRepositoryProvider = Provider<SavedProductRepository>(
  (ref) => MockSavedProductRepository(),
);

/// Chat threads with stores (spec 0011). Like the others it defaults to the
/// in memory mock and `main.dart` swaps in Supabase.
final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => MockChatRepository(),
);

/// The buyer's problem reports (spec 0021). Like the others it defaults to the
/// in memory mock, which reads its orders from [orderRepositoryProvider], and
/// `main.dart` swaps in Supabase.
final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) => MockReportRepository(ref.watch(orderRepositoryProvider)),
);

final sellerApplicationRepositoryProvider =
    Provider<SellerApplicationRepository>(
      (ref) => MockSellerApplicationRepository(),
    );

/// The seller's own products and drafts (spec 0015). Like the others it
/// defaults to the in memory mock and `main.dart` swaps in Supabase.
final sellerProductRepositoryProvider = Provider<SellerProductRepository>(
  (ref) => MockSellerProductRepository(),
);

/// The seller's Orders, Earnings and Reports (spec 0018). Like the others it
/// defaults to the in memory mock and `main.dart` swaps in Supabase.
final storeActivityRepositoryProvider = Provider<StoreActivityRepository>(
  (ref) => MockStoreActivityRepository(),
);

/// The seller's Notifications feed (no spec number yet). Defaults to the
/// in-memory mock and `main.dart` swaps in Supabase once available.
final storeNotificationRepositoryProvider =
    Provider<StoreNotificationRepository>(
      (ref) => MockStoreNotificationRepository(),
    );

/// The seller's store policies. In-memory mock until the backend has a
/// policies table.
final storePoliciesRepositoryProvider = Provider<StorePoliciesRepository>(
  (ref) => MockStorePoliciesRepository(),
);
