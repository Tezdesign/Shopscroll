import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/data/repositories/chat_repository.dart';
import 'package:marketplace_app/data/repositories/mock/mock_chat_repository.dart';

const _thread = 'conversation-002';
const _id1 = '00000000-0000-4000-8000-0000000000b1';
const _id2 = '00000000-0000-4000-8000-0000000000b2';
const _id3 = '00000000-0000-4000-8000-0000000000b3';

void main() {
  late MockChatRepository repo;
  setUp(() => repo = MockChatRepository(replyDelay: null));

  test(
    'a photo uploads under the sender folder and sends without text',
    () async {
      final path = await repo.uploadImage(
        senderId: 'mock-buyer',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(path, startsWith('mock-buyer/'));

      final sent = await repo.sendMessage(
        messageId: _id1,
        conversationId: _thread,
        imagePath: path,
      );
      expect(sent.imagePath, path);
      expect(sent.body, isNull);
      final row = (await repo.listConversations(role: ChatRole.buyer)).first;
      expect(row.lastMessage, 'Photo');
    },
  );

  test(
    'a photo that was not uploaded, or is not the sender\'s, is refused',
    () async {
      for (final path in ['mock-buyer/missing.jpg', 'someone-else/x.jpg']) {
        expect(
          () => repo.sendMessage(
            messageId: _id1,
            conversationId: _thread,
            imagePath: path,
          ),
          throwsA(
            isA<ChatException>().having(
              (e) => e.reason,
              'reason',
              ChatFailure.badImage,
            ),
          ),
          reason: path,
        );
      }
    },
  );

  test('a message with no text, photo or product is empty', () async {
    expect(
      () => repo.sendMessage(messageId: _id1, conversationId: _thread),
      throwsA(
        isA<ChatException>().having(
          (e) => e.reason,
          'reason',
          ChatFailure.empty,
        ),
      ),
    );
  });

  test('a product goes out with a message and alone', () async {
    final sent = await repo.sendMessage(
      messageId: _id1,
      conversationId: _thread,
      body: 'is this in stock?',
      productId: 'prod-001',
    );
    expect(sent.productId, 'prod-001');
    final alone = await repo.sendMessage(
      messageId: _id2,
      conversationId: _thread,
      productId: 'prod-002',
    );
    expect(alone.body, isNull);
    expect(
      (await repo.listConversations(role: ChatRole.buyer)).first.lastMessage,
      'Product',
    );
  });

  test(
    'deleting one\'s own message clears it, returns the photo path and fixes the preview',
    () async {
      final path = await repo.uploadImage(
        senderId: 'mock-buyer',
        bytes: Uint8List.fromList([9]),
      );
      await repo.sendMessage(
        messageId: _id1,
        conversationId: _thread,
        imagePath: path,
      );

      final cleared = await repo.deleteMessage(_id1);

      expect(cleared, path);
      final messages = await repo.getMessages(_thread);
      final gone = messages.firstWhere((m) => m.id == _id1);
      expect(gone.isDeleted, isTrue);
      expect(gone.body, isNull);
      expect(gone.imagePath, isNull);
      expect(
        (await repo.listConversations(role: ChatRole.buyer)).first.lastMessage,
        'Message deleted',
      );
      // Twice is a no op.
      expect(await repo.deleteMessage(_id1), isNull);
    },
  );

  test('another person\'s message cannot be deleted', () async {
    final messages = await repo.getMessages(_thread);
    expect(
      () => repo.deleteMessage(messages.first.id),
      throwsA(
        isA<ChatException>().having(
          (e) => e.reason,
          'reason',
          ChatFailure.notFound,
        ),
      ),
    );
  });

  test('blocking stops sending for both, and unblocking reopens it', () async {
    await repo.setBlocked(_thread, blocked: true);

    final info = await repo.getThreadInfo(conversationId: _thread);
    expect(info.buyerBlocked, isTrue);
    expect(info.storeBlocked, isFalse);
    expect(
      () =>
          repo.sendMessage(messageId: _id1, conversationId: _thread, body: 'x'),
      throwsA(
        isA<ChatException>().having(
          (e) => e.reason,
          'reason',
          ChatFailure.blocked,
        ),
      ),
    );
    // Old messages stay readable.
    expect(await repo.getMessages(_thread), isNotEmpty);

    await repo.setBlocked(_thread, blocked: false);
    final sent = await repo.sendMessage(
      messageId: _id3,
      conversationId: _thread,
      body: 'back',
    );
    expect(sent.body, 'back');
  });

  test('a block tells the inbox listeners', () async {
    final changed = repo.watchInbox().first;
    await repo.setBlocked(_thread, blocked: true);
    await changed;
  });
}
