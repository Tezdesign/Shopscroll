import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shopscroll_shared/models/chat_message.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';

import '../activity/activity_logic.dart';
import 'chat_attachments.dart';

/// A round store avatar, the 40 pixel one of Figma node 874:5937.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, this.url, this.size = 40});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.full),
      child: SizedBox(
        width: size,
        height: size,
        child: url == null
            ? const ColoredBox(color: AppColors.neutral200)
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                placeholder: (context, url) =>
                    const ColoredBox(color: AppColors.neutral200),
                errorWidget: (context, url, error) =>
                    const ColoredBox(color: AppColors.neutral200),
              ),
      ),
    );
  }
}

/// One message in the thread, in the pill style of Figma node 874:5937: blue
/// on the right for the person's own, grey on the left (with the store's
/// avatar, shown only on the first of a run) for the store's. A message that
/// is not stored yet is a little faded, and a failed one says "Not sent. Tap
/// to retry" under it; long pressing a failed one offers Remove (AC-19).
///
/// A message can carry a product card and a photo above its text (AC-9,
/// AC-10), and a deleted one reads "Message deleted" in place (AC-11). Long
/// pressing one's own recent message offers Delete ([onDelete], given only
/// while the 15 minutes last).
///
/// Deviations from the frame: no avatar beside the person's own bubbles (the
/// thread has no buyer photo to show), and the sending, failed, deleted, photo
/// and product states are not drawn in Figma.
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.otherName,
    this.otherAvatarUrl,
    this.showAvatar = true,
    this.localPhoto,
    this.onRetry,
    this.onRemove,
    this.onDelete,
  });

  final ChatMessage message;
  final bool mine;
  final String otherName;
  final String? otherAvatarUrl;
  final bool showAvatar;

  /// The photo while it is still on the phone, waiting to be sent.
  final Uint8List? localPhoto;
  final VoidCallback? onRetry;
  final VoidCallback? onRemove;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final failed = message.status == ChatMessageStatus.failed;
    final sending = message.status == ChatMessageStatus.sending;
    final deleted = message.isDeleted;
    final text = message.body ?? '';
    final hasPhoto = message.imagePath != null;
    final time = messageTimeLabel(message.createdAt, DateTime.now());
    final said = deleted
        ? 'a message that was deleted'
        : [
            if (message.productId != null) 'a product',
            if (hasPhoto) 'a photo',
            if (text.isNotEmpty) text,
          ].join(', ');

    final textBubble = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.base,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: deleted
            ? Colors.transparent
            : (mine ? AppColors.primary400 : AppColors.neutral600),
        border: deleted ? Border.all(color: AppColors.neutral300) : null,
        borderRadius: BorderRadius.circular(AppRadius.full),
      ),
      child: Text(
        deleted ? 'Message deleted' : text,
        style: TextStyle(
          fontFamily: AppTypography.fontFamilyBody,
          fontSize: AppTypography.sizeSm,
          height: AppTypography.lineHeightSm,
          fontStyle: deleted ? FontStyle.italic : FontStyle.normal,
          color: deleted ? AppColors.neutral600 : AppColors.neutral100,
        ),
      ),
    );

    final content = Opacity(
      opacity: sending ? 0.6 : 1,
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        spacing: AppSpacing.xs,
        children: [
          if (!deleted && message.productId != null)
            ChatProductCard(productId: message.productId!),
          if (!deleted && hasPhoto)
            ChatPhoto(
              path: localPhoto == null ? message.imagePath : null,
              bytes: localPhoto,
            ),
          if (deleted || text.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.7,
              ),
              child: textBubble,
            ),
        ],
      ),
    );

    final column = Column(
      crossAxisAlignment: mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        content,
        if (failed)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              'Not sent. Tap to retry',
              style: TextStyle(
                fontFamily: AppTypography.fontFamilyBody,
                fontSize: AppTypography.sizeXs,
                height: AppTypography.lineHeightXs,
                color: AppColors.error500,
              ),
            ),
          ),
      ],
    );

    final longPress = failed ? onRemove : onDelete;
    return Semantics(
      label:
          '${mine ? 'You' : otherName} said $said, $time'
          '${failed ? ', not sent, tap to retry' : ''}',
      button: failed,
      excludeSemantics: true,
      onTap: failed ? onRetry : null,
      onLongPress: longPress,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: failed ? onRetry : null,
        onLongPress: longPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.base,
            vertical: AppSpacing.xs,
          ),
          child: mine
              ? Align(alignment: Alignment.centerRight, child: column)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 40,
                      child: showAvatar
                          ? ChatAvatar(url: otherAvatarUrl)
                          : null,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(child: column),
                  ],
                ),
        ),
      ),
    );
  }
}
