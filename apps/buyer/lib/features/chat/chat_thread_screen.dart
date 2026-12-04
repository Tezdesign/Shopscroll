import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/models/chat_message.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';
import 'package:shopscroll_shared/widgets/app_button.dart';

import '../../core/area/app_area.dart';
import '../../data/providers/chat_providers.dart';
import '../../data/repositories/chat_repository.dart';
import '../activity/list_states.dart';
import '../seller_products/photo_picker.dart';
import '../store/store_page_screen.dart' show abbreviatedFollowerCount;
import 'chat_bubble.dart';
import 'chat_composer.dart';
import 'chat_logic.dart';

/// The chat thread with one store (spec 0011, AC-1, AC-3, AC-4, AC-19, AC-20),
/// or, as [ChatRole.store], with one customer (spec 0020, AC-3, AC-5). Open it
/// by [conversationId] from the Messages tab, by [storeId] from "Chat now" and
/// "Message", or by [orderId] from "Message customer" on an order, where the
/// thread may not exist yet. Nothing is stored until the first message is
/// sent.
///
/// Figma nodes 874:5806 (empty) and 874:5937 (with messages): a back arrow, the
/// store avatar and name (a tap opens the Store Page), the messages and the
/// composer. Deviations from the frames: no phone icon (there are no calls),
/// and the screen adds a log in prompt, a failure state and the retry line for
/// a message that was not sent, none of which the frames draw.
class ChatThreadScreen extends ConsumerStatefulWidget {
  const ChatThreadScreen({
    super.key,
    this.conversationId,
    this.storeId,
    this.orderId,
    this.productId,
    this.role = ChatRole.buyer,
  }) : assert(
         (conversationId != null ? 1 : 0) +
                 (storeId != null ? 1 : 0) +
                 (orderId != null ? 1 : 0) ==
             1,
         'Name a thread, a store or an order, exactly one.',
       );

  final String? conversationId;
  final String? storeId;
  final String? orderId;

  /// The product the person is asking about (spec 0011, AC-10): a card in the
  /// composer that goes out with their first message.
  final String? productId;
  final ChatRole role;

  @override
  ConsumerState<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends ConsumerState<ChatThreadScreen> {
  final _scroll = ScrollController();

  ChatTarget get _target => (
    conversationId: widget.conversationId,
    storeId: widget.storeId,
    orderId: widget.orderId,
    productId: widget.productId,
    role: widget.role,
  );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients &&
          _scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
        ref.read(chatThreadProvider(_target).notifier).loadOlder();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _report(Future<ChatFailure?> sent) async {
    final failure = await sent;
    if (!mounted || failure == null || failure == ChatFailure.failed) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(_failureText(failure))));
  }

  /// A store's refusal to start is worded for a store (spec 0020, AC-6).
  String _failureText(ChatFailure failure) =>
      widget.role == ChatRole.store && failure == ChatFailure.notAllowed
      ? "You can't start new conversations"
      : chatFailureText(failure);

  @override
  Widget build(BuildContext context) {
    final visitor = ref.watch(chatVisitorProvider);
    final thread = visitor ? null : ref.watch(chatThreadProvider(_target));
    final data = thread?.value;
    // A visitor never starts a thread, so the notifier is not even created.
    final notifier = visitor
        ? null
        : ref.read(chatThreadProvider(_target).notifier);
    final block = data == null ? null : blockState(data.info, widget.role);

    return Scaffold(
      backgroundColor: AppColors.white100,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _Header(
              name: data?.info.otherName ?? '',
              avatarUrl: data?.info.otherAvatarUrl,
              storeId: data?.info.otherId,
              backTo: widget.role == ChatRole.store
                  ? '/store/messages'
                  : '/activity',
              // Block needs a thread to put the flag on (spec 0011, AC-12).
              blocked: block?.byMe ?? false,
              onToggleBlock: data?.info.conversationId == null
                  ? null
                  : () => _report(notifier!.setBlocked(!block!.byMe)),
            ),
            Expanded(
              child: visitor
                  ? const _LogInPrompt()
                  : thread!.when(
                      loading: () => const ListLoading(),
                      error: (error, stackTrace) => _failure(error),
                      data: (state) => _messages(state),
                    ),
            ),
            if (data != null && block!.byMe)
              _BlockedBar(
                text: 'You blocked this person',
                action: 'Unblock',
                onAction: () => _report(notifier!.setBlocked(false)),
              )
            else if (data != null && block!.byOther)
              const _BlockedBar(text: "You can't reply to this conversation")
            else if (data != null)
              ChatComposer(
                onSend: (text) => _report(notifier.send(text)),
                onPhoto: _pickPhoto,
                onTyping: notifier!.onTyping,
                askingAbout: data.askingAbout,
                onDropAskingAbout: notifier.dropAskingAbout,
              ),
          ],
        ),
      ),
    );
  }

  Widget _failure(Object error) {
    if (error is ChatException && error.reason == ChatFailure.notAllowed) {
      return ListMessage(_failureText(ChatFailure.notAllowed));
    }
    return ListMessage(
      "Couldn't load this chat.",
      buttonLabel: 'Try again',
      onPressed: () => ref.invalidate(chatThreadProvider(_target)),
    );
  }

  Widget _messages(ChatThreadState state) {
    final all = state.all;
    if (all.isEmpty) return _EmptyThread(state: state, role: widget.role);

    final info = state.info;
    final notifier = ref.read(chatThreadProvider(_target).notifier);
    final newestFirst = all.reversed.toList();
    // "Typing..." is the newest row, so it sits at index 0 of the reversed list.
    final typing = state.typing ? 1 : 0;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: typing + newestFirst.length + (state.loadingMore ? 1 : 0),
      itemBuilder: (context, row) {
        if (typing == 1 && row == 0) return _TypingRow(name: info.otherName);
        final index = row - typing;
        if (index == newestFirst.length) return const ListLoading();
        final message = newestFirst[index];
        final mine = notifier.isMine(message);
        // The list is newest first, so the message before this one in time is
        // the next index.
        final earlier = index + 1 < newestFirst.length
            ? newestFirst[index + 1]
            : null;
        final startsRun = earlier == null || notifier.isMine(earlier) != mine;
        return ChatBubble(
          key: ValueKey(message.id),
          message: message,
          mine: mine,
          otherName: info.otherName,
          otherAvatarUrl: info.otherAvatarUrl,
          showAvatar: startsRun,
          localPhoto: message.imagePath == pendingPhotoPath
              ? notifier.photoOf(message.id)
              : null,
          onDelete: canDeleteMessage(message, mine: mine)
              ? () => _confirmDelete(notifier, message.id)
              : null,
          onRetry: message.status == ChatMessageStatus.failed
              ? () => _report(notifier.retry(message.id))
              : null,
          onRemove: message.status == ChatMessageStatus.failed
              ? () => _confirmRemove(notifier, message.id)
              : null,
        );
      },
    );
  }

  /// Opens the camera or the library, then sends the photo (AC-9). A file that
  /// cannot be read says so and sends nothing.
  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<PhotoSourceChoice>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.of(context).pop(PhotoSourceChoice.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from library'),
              onTap: () => Navigator.of(context).pop(PhotoSourceChoice.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final notifier = ref.read(chatThreadProvider(_target).notifier);
    try {
      final photos = await ref.read(photoPickerProvider)(source, max: 1);
      if (photos.isEmpty || !mounted) return;
      await _report(notifier.sendPhoto(photos.first));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(chatFailureText(ChatFailure.badImage))),
        );
    }
  }

  Future<void> _confirmDelete(ChatThreadNotifier notifier, String id) async {
    final delete = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Delete'),
          onTap: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (delete == true) await _report(notifier.deleteMessage(id));
  }

  Future<void> _confirmRemove(ChatThreadNotifier notifier, String id) async {
    final remove = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Remove'),
          onTap: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (remove == true) notifier.remove(id);
  }
}

/// The back arrow, the store avatar and the name (Figma node 874:5948). The
/// avatar and name open the Store Page once the store is known.
class _Header extends StatelessWidget {
  const _Header({
    required this.name,
    this.avatarUrl,
    this.storeId,
    required this.backTo,
    this.blocked = false,
    this.onToggleBlock,
  });

  final String name;
  final String? avatarUrl;
  final String? storeId;

  /// Whether the caller has blocked the other person, and the menu action that
  /// flips it. Null hides the menu (no thread yet).
  final bool blocked;
  final VoidCallback? onToggleBlock;

  /// Where Back goes when there is nothing to pop.
  final String backTo;

  @override
  Widget build(BuildContext context) {
    final open = storeId == null ? null : () => context.push('/store/$storeId');
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          Semantics(
            button: true,
            label: 'Back',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  context.canPop() ? context.pop() : context.go(backTo),
              child: const SizedBox(
                width: 56,
                height: 56,
                child: Icon(Icons.chevron_left, size: 28),
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              button: open != null,
              label: name.isEmpty ? null : '$name, open store page',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: open,
                child: Row(
                  children: [
                    ChatAvatar(url: avatarUrl, size: 30),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppTypography.fontFamilyDisplay,
                          fontSize: AppTypography.sizeLg,
                          height: AppTypography.lineHeightLg,
                          fontWeight: FontWeight.w600,
                          color: AppColors.neutral1100,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (onToggleBlock != null)
            Semantics(
              button: true,
              label: 'More options',
              excludeSemantics: true,
              child: PopupMenuButton<void>(
                icon: const Icon(Icons.more_vert),
                constraints: const BoxConstraints(minWidth: 44),
                itemBuilder: (context) => [
                  PopupMenuItem<void>(
                    onTap: onToggleBlock,
                    child: Text(blocked ? 'Unblock' : 'Block'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// What replaces the composer while the thread is blocked (spec 0011, AC-12):
/// "You blocked this person" with Unblock for the one who blocked, and "You
/// can't reply to this conversation" for the other. Old messages stay above it.
class _BlockedBar extends StatelessWidget {
  const _BlockedBar({required this.text, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.neutral100,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.base,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontFamily: AppTypography.fontFamilyBody,
                    fontSize: AppTypography.sizeSm,
                    height: AppTypography.lineHeightSm,
                    color: AppColors.neutral700,
                  ),
                ),
              ),
              if (action != null)
                Semantics(
                  button: true,
                  label: action,
                  excludeSemantics: true,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: onAction,
                    child: Text(action!),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Typing..." under the last message while the other person types (spec 0011,
/// AC-7), in the left bubble style of Figma node 874:5978.
class _TypingRow extends StatelessWidget {
  const _TypingRow({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: '$name is typing',
      excludeSemantics: true,
      child: const Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.base,
          vertical: AppSpacing.xs,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Typing...',
            style: TextStyle(
              fontFamily: AppTypography.fontFamilyBody,
              fontSize: AppTypography.sizeSm,
              height: AppTypography.lineHeightSm,
              color: AppColors.neutral600,
            ),
          ),
        ),
      ),
    );
  }
}

/// The thread with nothing in it yet (Figma node 874:5806): the store avatar,
/// name, abbreviated follower count and "Ask NAME about anything you want"
/// (AC-3).
class _EmptyThread extends StatelessWidget {
  const _EmptyThread({required this.state, required this.role});

  final ChatThreadState state;
  final ChatRole role;

  @override
  Widget build(BuildContext context) {
    final info = state.info;
    final followers = info.otherFollowerCount;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ChatAvatar(url: info.otherAvatarUrl, size: 80),
            const SizedBox(height: AppSpacing.md),
            Text(
              info.otherName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AppTypography.fontFamilyDisplay,
                fontSize: AppTypography.sizeXl,
                height: AppTypography.lineHeightXl,
                fontWeight: FontWeight.w600,
                color: AppColors.neutral1100,
              ),
            ),
            if (followers != null)
              Text(
                '${abbreviatedFollowerCount(followers)} followers',
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamilyBody,
                  fontSize: AppTypography.sizeSm,
                  height: AppTypography.lineHeightSm,
                  fontWeight: FontWeight.w600,
                  color: AppColors.neutral700,
                ),
              ),
            const SizedBox(height: AppSpacing.xl),
            Text(
              role == ChatRole.store
                  ? 'Say hello to ${info.otherName}'
                  : 'Ask ${info.otherName} about anything you want',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AppTypography.fontFamilyDisplay,
                fontSize: AppTypography.sizeLg,
                height: AppTypography.lineHeightLg,
                fontWeight: FontWeight.w600,
                color: AppColors.neutral1100,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What a visitor sees instead of the thread: a Log in button that comes back
/// to this same page afterwards (AC-1).
class _LogInPrompt extends ConsumerWidget {
  const _LogInPrompt();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Log in to message this store',
              textAlign: TextAlign.center,
              style: AppTypography.titleLarge.copyWith(
                color: AppColors.neutral1100,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppButton(
              label: 'Log in',
              onPressed: () {
                ref.read(loginReturnPathProvider.notifier).state =
                    GoRouterState.of(context).uri.toString();
                context.push('/welcome');
              },
            ),
          ],
        ),
      ),
    );
  }
}
