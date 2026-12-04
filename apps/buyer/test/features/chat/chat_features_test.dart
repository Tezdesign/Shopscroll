import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:marketplace_app/data/providers/network_delay.dart';
import 'package:marketplace_app/data/repositories/chat_repository.dart';
import 'package:marketplace_app/data/repositories/mock/mock_chat_repository.dart';
import 'package:marketplace_app/data/repositories/repository_providers.dart';
import 'package:marketplace_app/features/chat/chat_attachments.dart';
import 'package:marketplace_app/features/chat/chat_bubble.dart';
import 'package:marketplace_app/features/chat/chat_thread_screen.dart';
import 'package:marketplace_app/features/seller_products/photo_picker.dart';
import 'package:shopscroll_shared/models/chat_thread_info.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';

// A real 1 by 1 PNG, so the photo bubble can draw it.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

const _thread = 'conversation-002';

class _TooLate extends MockChatRepository {
  _TooLate() : super(replyDelay: null);

  @override
  Future<String?> deleteMessage(String messageId) =>
      throw const ChatException(ChatFailure.tooLate);
}

class _BlockedByStore extends MockChatRepository {
  _BlockedByStore() : super(replyDelay: null);

  @override
  Future<ChatThreadInfo> getThreadInfo({
    String? conversationId,
    String? storeId,
    String? orderId,
    ChatRole role = ChatRole.buyer,
  }) async {
    final info = await super.getThreadInfo(
      conversationId: conversationId,
      storeId: storeId,
      orderId: orderId,
      role: role,
    );
    return info.copyWith(storeBlocked: true);
  }
}

class _Typing extends MockChatRepository {
  _Typing() : super(replyDelay: null);

  final typing = StreamController<void>.broadcast();

  @override
  Stream<void> watchTyping(String conversationId) => typing.stream;
}

Widget _wrap(Widget screen, {List<Override> overrides = const []}) {
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (context, state) => screen)],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
  );
}

Future<void> _open(WidgetTester tester, Widget app) async {
  await tester.pumpWidget(app);
  await tester.pump(mockNetworkDelay);
  await tester.pump(mockNetworkDelay);
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.byIcon(Icons.send_rounded));
  await tester.pump();
  await tester.pump(mockNetworkDelay);
  await tester.pump(mockNetworkDelay);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(mockNetworkDelay);
  await tester.pump(mockNetworkDelay);
}

Widget _screen(
  MockChatRepository repo, {
  String? productId,
  List<Override> extra = const [],
}) => _wrap(
  productId == null
      ? const ChatThreadScreen(conversationId: _thread)
      : ChatThreadScreen(storeId: 'seller-pullandbear', productId: productId),
  overrides: [chatRepositoryProvider.overrideWithValue(repo), ...extra],
);

void main() {
  testWidgets('AC-9 a photo is picked, shows at once, and is sent', (
    tester,
  ) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(
      tester,
      _screen(
        repo,
        extra: [
          photoPickerProvider.overrideWithValue(
            (source, {required max}) async => [_png],
          ),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from library'));
    await tester.pump();
    await tester.pump();
    // The photo is on the screen before the upload finishes.
    expect(find.byType(ChatPhoto), findsOneWidget);
    await _settle(tester);
    await _settle(tester);

    expect(repo.storedImagePaths, hasLength(1));
    final sent = tester
        .widgetList<ChatBubble>(find.byType(ChatBubble))
        .firstWhere((b) => b.message.imagePath != null);
    expect(sent.mine, isTrue);
    expect(sent.message.imagePath, startsWith('mock-buyer/'));
    expect(find.byType(ChatPhoto), findsOneWidget);
  });

  testWidgets('AC-10 the Asking about card goes out with the first message', (
    tester,
  ) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(tester, _screen(repo, productId: 'prod-001'));

    expect(find.text('Asking about'), findsOneWidget);
    expect(find.textContaining('Oversized Blazer Dress'), findsOneWidget);

    await _type(tester, 'is this in stock?');

    expect(find.text('Asking about'), findsNothing);
    expect(find.byType(ChatProductCard), findsOneWidget);
    final bubble = tester
        .widgetList<ChatBubble>(find.byType(ChatBubble))
        .firstWhere((b) => b.message.productId != null);
    expect(bubble.message.productId, 'prod-001');
    expect(bubble.message.body, 'is this in stock?');

    // A second message carries no product.
    await _type(tester, 'thanks');
    expect(find.byType(ChatProductCard), findsOneWidget);
  });

  testWidgets('AC-10 dropping the card sends nothing', (tester) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(tester, _screen(repo, productId: 'prod-001'));

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(find.text('Asking about'), findsNothing);
    expect(find.byType(ChatBubble), findsNothing);
  });

  testWidgets('AC-10 a removed product says Product unavailable', (
    tester,
  ) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(tester, _screen(repo, productId: 'gone-product'));

    expect(find.textContaining('Product unavailable'), findsOneWidget);
    await _type(tester, 'hello');
    expect(find.text('Product unavailable'), findsOneWidget);
  });

  testWidgets('AC-11 long pressing one\'s own message deletes it in place', (
    tester,
  ) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(tester, _screen(repo));
    await _type(tester, 'oops wrong chat');

    await tester.longPress(find.text('oops wrong chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    // It shows as deleted at once, before the server answers.
    expect(find.text('Message deleted'), findsOneWidget);
    expect(find.text('oops wrong chat'), findsNothing);
    await _settle(tester);

    expect(find.text('Message deleted'), findsOneWidget);
  });

  testWidgets('AC-11 the store\'s message offers no Delete', (tester) async {
    final repo = MockChatRepository(replyDelay: null);
    await _open(tester, _screen(repo));

    await tester.longPress(
      find.text('Thanks for your order, it ships tomorrow morning.'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('AC-11 a refused delete brings the message back and says why', (
    tester,
  ) async {
    final repo = _TooLate();
    await _open(tester, _screen(repo));
    await _type(tester, 'too late to delete');

    await tester.longPress(find.text('too late to delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await _settle(tester);

    expect(find.text('too late to delete'), findsOneWidget);
    expect(find.text("It's too late to delete this message"), findsOneWidget);
  });

  testWidgets(
    'AC-12 blocking replaces the composer, and Unblock brings it back',
    (tester) async {
      final repo = MockChatRepository(replyDelay: null);
      await _open(tester, _screen(repo));

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block'));
      await tester.pump();
      await _settle(tester);

      expect(find.text('You blocked this person'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      // The old message stays readable.
      expect(
        find.text('Thanks for your order, it ships tomorrow morning.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Unblock'));
      await tester.pump();
      await _settle(tester);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('You blocked this person'), findsNothing);
    },
  );

  testWidgets('AC-12 the blocked person cannot reply and cannot lift it', (
    tester,
  ) async {
    await _open(tester, _screen(_BlockedByStore()));

    expect(find.text("You can't reply to this conversation"), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Unblock'), findsNothing);
  });

  testWidgets('AC-7 Typing... shows while the other person types, then goes', (
    tester,
  ) async {
    final repo = _Typing();
    await _open(tester, _screen(repo));
    expect(find.text('Typing...'), findsNothing);

    repo.typing.add(null);
    await tester.pump();
    expect(find.text('Typing...'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Typing...'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Typing...'), findsNothing);
  });

  testWidgets(
    'AC-7 the store types after a message, and its answer clears Typing...',
    (tester) async {
      final repo = MockChatRepository(replyDelay: const Duration(seconds: 2));
      await _open(tester, _screen(repo));
      await _type(tester, 'hello');

      expect(find.text('Typing...'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        find.text('Thanks for your message! We will get back to you shortly.'),
        findsOneWidget,
      );
      expect(find.text('Typing...'), findsNothing);
      await _settle(tester);
    },
  );

  testWidgets(
    'AC-22 the photo, send and menu controls have labels and 44 tap areas',
    (tester) async {
      final repo = MockChatRepository(replyDelay: null);
      await _open(tester, _screen(repo));

      for (final icon in [
        Icons.add_photo_alternate_outlined,
        Icons.more_vert,
      ]) {
        final size = tester.getSize(
          find
              .ancestor(
                of: find.byIcon(icon),
                matching: find.byType(IconButton),
              )
              .first,
        );
        expect(size.width, greaterThanOrEqualTo(44), reason: '$icon');
        expect(size.height, greaterThanOrEqualTo(44), reason: '$icon');
      }
      final handle = tester.ensureSemantics();
      await tester.pump();
      expect(find.bySemanticsLabel('Add a photo'), findsOneWidget);
      expect(find.bySemanticsLabel('More options'), findsOneWidget);
      expect(find.bySemanticsLabel('Send message'), findsOneWidget);
      handle.dispose();
    },
  );
}
