import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopscroll_shared/models/chat_message.dart';
import 'package:shopscroll_shared/models/chat_thread_info.dart';
import 'package:shopscroll_shared/models/conversation.dart';
import 'package:shopscroll_shared/models/ids.dart';

import '../../core/area/app_area.dart';
import '../../core/config/clerk_config.dart';
import '../../features/chat/chat_logic.dart';
import '../repositories/chat_repository.dart';
import '../repositories/repository_providers.dart';

/// True for a visitor who must log in before chatting (spec 0011, AC-1). The
/// app without Clerk configured has no accounts at all, and chats there run on
/// the in memory mock, so nobody is a visitor.
final chatVisitorProvider = Provider<bool>(
  (ref) => ClerkConfig.isConfigured && ref.watch(signedInUserIdProvider) == null,
);

/// Which thread a screen shows, and as whom: an existing one by
/// [conversationId], a store by [storeId] that may not have one yet (buyer
/// role), or an order by [orderId] (store role, spec 0020). Exactly one of the
/// three is set. [productId] is the product the person is asking about: it
/// goes out with the first message they send (spec 0011, AC-10).
typedef ChatTarget = ({
  String? conversationId,
  String? storeId,
  String? orderId,
  String? productId,
  ChatRole role,
});

/// The sender of a message the server has not stored yet. The screen tells own
/// messages from the store's by comparing the sender with the store's id, so
/// any value that is not the store's works.
const String _pendingSender = 'me';

class ChatThreadState {
  const ChatThreadState({
    required this.info,
    this.messages = const [],
    this.pending = const [],
    this.hasMore = false,
    this.loadingMore = false,
    this.typing = false,
    this.askingAbout,
  });

  final ChatThreadInfo info;

  /// Stored messages, oldest first.
  final List<ChatMessage> messages;

  /// Messages still sending or failed, in the order they were typed. They stay
  /// at the bottom whatever the phone's clock says (AC-18).
  final List<ChatMessage> pending;
  final bool hasMore;
  final bool loadingMore;

  /// The other person is typing right now (AC-7).
  final bool typing;

  /// The product card in the composer, until the first message goes out
  /// (AC-10).
  final String? askingAbout;

  List<ChatMessage> get all => [...messages, ...pending];

  ChatThreadState copyWith({
    ChatThreadInfo? info,
    List<ChatMessage>? messages,
    List<ChatMessage>? pending,
    bool? hasMore,
    bool? loadingMore,
    bool? typing,
    String? askingAbout,
    bool dropAskingAbout = false,
  }) {
    return ChatThreadState(
      info: info ?? this.info,
      messages: messages ?? this.messages,
      pending: pending ?? this.pending,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
      typing: typing ?? this.typing,
      askingAbout: dropAskingAbout ? null : (askingAbout ?? this.askingAbout),
    );
  }
}

/// One chat thread, as if fetched from `GET /chats/:id` (spec 0011). Sending
/// is optimistic: the bubble is added at once as sending, and settles when the
/// server answers, or stays as failed with its text so a retry (the same
/// message id) loses nothing (AC-4, AC-5, AC-19).
///
/// No automatic retry, so a failed load reaches the screen as an error with
/// its own "Try again" button (AC-20).
final chatThreadProvider = AsyncNotifierProvider.autoDispose
    .family<ChatThreadNotifier, ChatThreadState, ChatTarget>(
      ChatThreadNotifier.new,
      retry: (retryCount, error) => null,
    );

class ChatThreadNotifier extends AsyncNotifier<ChatThreadState> {
  ChatThreadNotifier(this.target);

  final ChatTarget target;

  StreamSubscription<ChatMessage>? _live;
  StreamSubscription<void>? _typingSub;
  StreamSubscription<void>? _inboxSub;
  Timer? _typingTimer;
  DateTime? _typingSentAt;
  // Sends run one after another, so the server stores them in typed order.
  Future<void> _tail = Future.value();

  // A photo waits here, by message id, until it is uploaded and sent, so a
  // failed send keeps it for a retry. [_uploaded] remembers the storage path
  // once the file is up, so a retry never uploads it twice (AC-9, AC-19).
  final Map<String, Uint8List> _photos = {};
  final Map<String, String> _uploaded = {};

  @override
  Future<ChatThreadState> build() async {
    ref.onDispose(() {
      _live?.cancel();
      _typingSub?.cancel();
      _inboxSub?.cancel();
      _typingTimer?.cancel();
    });
    final repository = ref.watch(chatRepositoryProvider);
    final info = await repository.getThreadInfo(
      conversationId: target.conversationId,
      storeId: target.storeId,
      orderId: target.orderId,
      role: target.role,
    );
    final id = info.conversationId;
    if (id == null) {
      return ChatThreadState(info: info, askingAbout: target.productId);
    }

    _watch(id);
    unawaited(repository.markRead(id));
    final page = await repository.getMessages(id, limit: chatPageSize);
    return ChatThreadState(
      info: info,
      messages: mergeChatMessages(const [], page),
      hasMore: page.length == chatPageSize,
      askingAbout: target.productId,
    );
  }

  /// Whether [message] is the caller's own. A buyer's thread knows the store's
  /// id, so anything else is theirs. A store never receives the customer's id,
  /// so it compares with its own (spec 0020, AC-8).
  bool isMine(ChatMessage message) {
    final info = state.value?.info;
    if (message.senderId == _pendingSender) return true;
    if (target.role == ChatRole.buyer) return message.senderId != info?.otherId;
    final me = info?.selfId ?? ref.read(signedInUserIdProvider);
    return message.senderId == me;
  }

  void _watch(String conversationId) {
    final repository = ref.read(chatRepositoryProvider);
    _live?.cancel();
    _live = repository.watchMessages(conversationId).listen(_onLive);
    _typingSub?.cancel();
    _typingSub = repository.watchTyping(conversationId).listen((_) {
      final current = state.value;
      if (current == null) return;
      state = AsyncData(current.copyWith(typing: true));
      _typingTimer?.cancel();
      _typingTimer = Timer(typingHold, _stopTyping);
    });
    // A block, an unblock or a read mark on this thread changes its row, so the
    // flags are read again (AC-12).
    _inboxSub?.cancel();
    _inboxSub = repository.watchInbox().listen((_) => _refreshInfo());
  }

  void _stopTyping() {
    _typingTimer?.cancel();
    final current = state.value;
    if (current != null && current.typing && ref.mounted) {
      state = AsyncData(current.copyWith(typing: false));
    }
  }

  Future<void> _refreshInfo() async {
    final current = state.value;
    final id = current?.info.conversationId;
    if (current == null || id == null) return;
    try {
      final info = await ref
          .read(chatRepositoryProvider)
          .getThreadInfo(conversationId: id, role: target.role);
      if (!ref.mounted) return;
      final latest = state.value;
      if (latest == null) return;
      // Only the block flags can change under an open thread.
      state = AsyncData(
        latest.copyWith(
          info: latest.info.copyWith(
            buyerBlocked: info.buyerBlocked,
            storeBlocked: info.storeBlocked,
          ),
        ),
      );
    } catch (_) {}
  }

  /// A message from either side: it replaces its own pending copy, and one
  /// that is already stored is not added twice (AC-6).
  void _onLive(ChatMessage message) {
    final current = state.value;
    if (current == null) return;
    // A message from the other side while the thread is open is read at once
    // (spec 0011, AC-8).
    final id = current.info.conversationId;
    final fromOther = !isMine(message);
    if (id != null && fromOther) {
      unawaited(ref.read(chatRepositoryProvider).markRead(id));
      _typingTimer?.cancel();
    }
    state = AsyncData(
      current.copyWith(
        // Their answer ends "Typing..." (AC-7).
        typing: fromOther ? false : current.typing,
        messages: mergeChatMessages(current.messages, [message]),
        pending: [
          for (final p in current.pending)
            if (p.id != message.id) p,
        ],
      ),
    );
  }

  /// Adds the bubble at once and sends it. Returns why the send failed, or
  /// null when it worked, so the screen can say "Slow down" (AC-13).
  Future<ChatFailure?> send(String text) {
    if (!canSendChat(text)) return Future.value();
    return _enqueue(text: text.trim());
  }

  /// Sends one photo, with an optional caption (AC-9). The bubble shows the
  /// photo from the phone at once, and the upload happens in the send, so a
  /// failure keeps the photo for a retry.
  Future<ChatFailure?> sendPhoto(Uint8List bytes, {String caption = ''}) {
    return _enqueue(text: caption.trim(), photo: bytes);
  }

  /// The photo of a message that is still on the phone, for its bubble.
  Uint8List? photoOf(String messageId) => _photos[messageId];

  Future<ChatFailure?> _enqueue({required String text, Uint8List? photo}) {
    final current = state.value;
    if (current == null) return Future.value();
    final id = newUuid();
    // The "Asking about" card goes out with the first message, text or photo
    // (AC-10), and stays on a failed one so a retry keeps it.
    final product = current.askingAbout;
    if (photo != null) _photos[id] = photo;
    final message = ChatMessage(
      id: id,
      conversationId: current.info.conversationId ?? '',
      senderId: _pendingSender,
      body: text.isEmpty ? null : text,
      imagePath: photo == null ? null : pendingPhotoPath,
      productId: product,
      createdAt: DateTime.now(),
      status: ChatMessageStatus.sending,
    );
    state = AsyncData(
      current.copyWith(
        pending: [...current.pending, message],
        dropAskingAbout: product != null,
      ),
    );
    return _deliver(message.id);
  }

  /// Drops the "Asking about" card without sending it (AC-10).
  void dropAskingAbout() {
    final current = state.value;
    if (current == null || current.askingAbout == null) return;
    state = AsyncData(current.copyWith(dropAskingAbout: true));
  }

  /// Tells the other person that the caller is typing, at most every 2
  /// seconds (AC-7). Nothing is sent before the thread exists.
  void onTyping() {
    final id = state.value?.info.conversationId;
    if (id == null) return;
    final now = DateTime.now();
    final last = _typingSentAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      return;
    }
    _typingSentAt = now;
    unawaited(ref.read(chatRepositoryProvider).sendTyping(id));
  }

  /// Deletes one of the caller's own messages (AC-11). It shows as deleted at
  /// once and comes back if the server refuses. The photo file is removed
  /// afterwards, best effort.
  Future<ChatFailure?> deleteMessage(String messageId) async {
    final current = state.value;
    if (current == null) return null;
    final at = current.messages.indexWhere((m) => m.id == messageId);
    if (at < 0) return null;
    final before = current.messages[at];
    final cleared = ChatMessage(
      id: before.id,
      conversationId: before.conversationId,
      senderId: before.senderId,
      createdAt: before.createdAt,
      deletedAt: DateTime.now(),
    );
    void put(ChatMessage m) {
      final latest = state.value;
      if (latest == null || !ref.mounted) return;
      state = AsyncData(
        latest.copyWith(
          messages: [
            for (final x in latest.messages)
              if (x.id == m.id) m else x,
          ],
        ),
      );
    }

    put(cleared);
    final repository = ref.read(chatRepositoryProvider);
    try {
      final path = await repository.deleteMessage(messageId);
      if (path != null) unawaited(repository.removeImage(path));
      return null;
    } on ChatException catch (error) {
      put(before);
      return error.reason;
    } catch (_) {
      put(before);
      return ChatFailure.failed;
    }
  }

  /// Blocks or unblocks the other person (AC-12). The flag changes at once and
  /// goes back if the server refuses.
  Future<ChatFailure?> setBlocked(bool blocked) async {
    final current = state.value;
    final id = current?.info.conversationId;
    if (current == null || id == null) return null;
    ChatThreadInfo withFlag(ChatThreadInfo info, bool value) =>
        target.role == ChatRole.buyer
        ? info.copyWith(buyerBlocked: value)
        : info.copyWith(storeBlocked: value);
    final was = blockState(current.info, target.role).byMe;
    void put(bool value) {
      final latest = state.value;
      if (latest == null || !ref.mounted) return;
      state = AsyncData(latest.copyWith(info: withFlag(latest.info, value)));
    }

    put(blocked);
    try {
      await ref.read(chatRepositoryProvider).setBlocked(id, blocked: blocked);
      return null;
    } on ChatException catch (error) {
      put(was);
      return error.reason;
    } catch (_) {
      put(was);
      return ChatFailure.failed;
    }
  }

  /// Tries a failed message again with the same id (AC-5, AC-19).
  Future<ChatFailure?> retry(String messageId) {
    _setStatus(messageId, ChatMessageStatus.sending);
    return _deliver(messageId);
  }

  /// Drops a failed message from the thread (AC-19).
  void remove(String messageId) {
    final current = state.value;
    if (current == null) return;
    _photos.remove(messageId);
    final uploaded = _uploaded.remove(messageId);
    if (uploaded != null) {
      unawaited(ref.read(chatRepositoryProvider).removeImage(uploaded));
    }
    state = AsyncData(
      current.copyWith(
        pending: [
          for (final p in current.pending)
            if (p.id != messageId) p,
        ],
      ),
    );
  }

  /// The next 30 older messages, when the person scrolls to the top (AC-3).
  Future<void> loadOlder() async {
    final current = state.value;
    final id = current?.info.conversationId;
    if (current == null ||
        id == null ||
        !current.hasMore ||
        current.loadingMore ||
        current.messages.isEmpty) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final page = await ref
          .read(chatRepositoryProvider)
          .getMessages(id, before: current.messages.first, limit: chatPageSize);
      if (!ref.mounted) return;
      final latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          messages: mergeChatMessages(latest.messages, page),
          hasMore: page.length == chatPageSize,
          loadingMore: false,
        ),
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = AsyncData((state.value ?? current).copyWith(loadingMore: false));
    }
  }

  Future<ChatFailure?> _deliver(String messageId) {
    final done = Completer<ChatFailure?>();
    _tail = _tail.then((_) async {
      done.complete(await _sendOne(messageId));
    });
    return done.future;
  }

  Future<ChatFailure?> _sendOne(String messageId) async {
    final message = _pendingMessage(messageId);
    if (message == null) return null;
    final repository = ref.read(chatRepositoryProvider);
    final id = state.value?.info.conversationId;
    try {
      // The photo goes up first, once, and its path is kept for a retry.
      final photo = _photos[messageId];
      if (photo != null && !_uploaded.containsKey(messageId)) {
        final sender =
            ref.read(signedInUserIdProvider) ??
            state.value?.info.selfId ??
            '';
        _uploaded[messageId] = await repository.uploadImage(
          senderId: sender,
          bytes: photo,
        );
      }
      final stored = await repository.sendMessage(
        messageId: messageId,
        conversationId: id,
        storeId: id == null ? target.storeId : null,
        orderId: id == null ? target.orderId : null,
        role: target.role,
        body: message.body,
        imagePath: _uploaded[messageId],
        productId: message.productId,
      );
      _photos.remove(messageId);
      _uploaded.remove(messageId);
      if (!ref.mounted) return null;
      final current = state.value;
      if (current == null) return null;
      final created = current.info.conversationId == null;
      state = AsyncData(
        current.copyWith(
          info: created
              ? current.info.copyWith(conversationId: stored.conversationId)
              : null,
          messages: mergeChatMessages(current.messages, [stored]),
          pending: [
            for (final p in current.pending)
              if (p.id != messageId) p,
          ],
        ),
      );
      if (created) _watch(stored.conversationId);
      return null;
    } on ChatException catch (error) {
      if (ref.mounted) _setStatus(messageId, ChatMessageStatus.failed);
      return error.reason;
    } catch (_) {
      if (ref.mounted) _setStatus(messageId, ChatMessageStatus.failed);
      return ChatFailure.failed;
    }
  }

  ChatMessage? _pendingMessage(String messageId) {
    final pending = state.value?.pending ?? const [];
    for (final p in pending) {
      if (p.id == messageId) return p;
    }
    return null;
  }

  void _setStatus(String messageId, ChatMessageStatus status) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(
        pending: [
          for (final p in current.pending)
            if (p.id == messageId) p.copyWith(status: status) else p,
        ],
      ),
    );
  }
}

/// How many threads the inbox asks for at a time (spec 0011, AC-2).
const chatInboxPageSize = 20;

/// The rows loaded so far for the Messages tab, and whether more follow.
class ChatInboxState {
  const ChatInboxState({
    required this.conversations,
    required this.hasMore,
    this.loadingMore = false,
    this.loadMoreFailed = false,
  });

  final List<Conversation> conversations;
  final bool hasMore;
  final bool loadingMore;
  final bool loadMoreFailed;

  ChatInboxState copyWith({
    List<Conversation>? conversations,
    bool? hasMore,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) => ChatInboxState(
    conversations: conversations ?? this.conversations,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
  );
}

/// The buyer's chat threads, newest first, as if fetched from `GET /chats`
/// (spec 0011, AC-2). The first page loads when the Messages tab opens;
/// [ChatInboxNotifier.loadMore] adds the next 20 by keyset. A change to any of
/// the person's threads reloads what is already on screen without a spinner.
/// No automatic retry, so a failed load reaches the tab as an error with its
/// own "Try again" (AC-20).
final chatInboxProvider =
    AsyncNotifierProvider.autoDispose<ChatInboxNotifier, ChatInboxState>(
      () => ChatInboxNotifier(ChatRole.buyer),
      retry: (retryCount, error) => null,
    );

/// The seller's inbox: the threads where the signed in seller is the store
/// (spec 0020, AC-1). Same paging and live reload as [chatInboxProvider].
final storeInboxProvider =
    AsyncNotifierProvider.autoDispose<ChatInboxNotifier, ChatInboxState>(
      () => ChatInboxNotifier(ChatRole.store),
      retry: (retryCount, error) => null,
    );

class ChatInboxNotifier extends AsyncNotifier<ChatInboxState> {
  ChatInboxNotifier(this.role);

  final ChatRole role;

  @override
  Future<ChatInboxState> build() async {
    final repository = ref.watch(chatRepositoryProvider);
    final sub = repository.watchInbox().listen((_) => _refresh());
    ref.onDispose(sub.cancel);
    final rows = await repository.listConversations(
      role: role,
      limit: chatInboxPageSize,
    );
    return ChatInboxState(
      conversations: rows,
      hasMore: rows.length == chatInboxPageSize,
    );
  }

  /// Reloads the rows already shown (at least one page) and keeps them on
  /// screen while it does. A failure keeps the old rows.
  Future<void> _refresh() async {
    final current = state.value;
    if (current == null || current.loadingMore) return;
    final want = current.conversations.length < chatInboxPageSize
        ? chatInboxPageSize
        : current.conversations.length;
    try {
      final rows = await ref
          .read(chatRepositoryProvider)
          .listConversations(role: role, limit: want);
      if (!ref.mounted) return;
      state = AsyncData(
        current.copyWith(conversations: rows, hasMore: rows.length == want),
      );
    } catch (_) {}
  }

  /// The next 20 older threads (AC-2).
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null ||
        !current.hasMore ||
        current.loadingMore ||
        current.conversations.isEmpty) {
      return;
    }
    state = AsyncData(
      current.copyWith(loadingMore: true, loadMoreFailed: false),
    );
    try {
      final rows = await ref
          .read(chatRepositoryProvider)
          .listConversations(
            role: role,
            before: current.conversations.last,
            limit: chatInboxPageSize,
          );
      if (!ref.mounted) return;
      final latest = state.value ?? current;
      final known = {for (final c in latest.conversations) c.id};
      state = AsyncData(
        latest.copyWith(
          conversations: [
            ...latest.conversations,
            for (final c in rows)
              if (!known.contains(c.id)) c,
          ],
          hasMore: rows.length == chatInboxPageSize,
          loadingMore: false,
        ),
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = AsyncData(
        (state.value ?? current).copyWith(
          loadingMore: false,
          loadMoreFailed: true,
        ),
      );
    }
  }
}

/// How many of the buyer's threads are unread, as if fetched from
/// `GET /chats/unread` (AC-8). Drives the dot on the Activity tab. A failure
/// counts as zero: a dot that cannot be drawn is not worth an error.
final chatUnreadCountProvider = _unreadProvider(ChatRole.buyer);

/// The same for the seller: threads where the seller is the store. Drives the
/// dot on the Messages tab and on the header chat icons (spec 0020, AC-2).
final storeUnreadCountProvider = _unreadProvider(ChatRole.store);

FutureProvider<int> _unreadProvider(ChatRole role) =>
    FutureProvider.autoDispose<int>((ref) async {
      final repository = ref.watch(chatRepositoryProvider);
      final sub = repository.watchInbox().listen((_) => ref.invalidateSelf());
      ref.onDispose(sub.cancel);
      try {
        return await repository.unreadCount(role);
      } catch (_) {
        return 0;
      }
    }, retry: (retryCount, error) => null);

/// A one hour link to a stored chat photo, as if fetched from
/// `GET /chats/images/:path` (spec 0011, AC-9). Null when the file cannot be
/// read, and the bubble then shows a grey square.
final chatImageUrlProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, path) => ref.watch(chatRepositoryProvider).signedImageUrl(path),
  retry: (retryCount, error) => null,
);
