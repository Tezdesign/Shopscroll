import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';

import 'chat_attachments.dart';
import 'chat_logic.dart';

/// The message field of Figma nodes 874:5806 and 874:5937: a pill with the
/// hint "Type your message" and the send button at its right end. The send
/// button is on only when the trimmed text is not empty, and the field stops
/// at 2000 characters (AC-4).
///
/// A photo button sits at the left end of the pill ([onPhoto], AC-9), the
/// "Asking about" card above it carries a product until the first message goes
/// out ([askingAbout], AC-10), and typing tells the other person ([onTyping],
/// AC-7).
///
/// Deviations from the frame: the emoji icon is the send button, and the mic
/// is replaced by the photo button (there are no voice notes).
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.onSend,
    this.onPhoto,
    this.onTyping,
    this.askingAbout,
    this.onDropAskingAbout,
  });

  final void Function(String text) onSend;
  final VoidCallback? onPhoto;
  final VoidCallback? onTyping;
  final String? askingAbout;
  final VoidCallback? onDropAskingAbout;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (_controller.text.isNotEmpty) widget.onTyping?.call();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text;
    if (!canSendChat(text)) return;
    _controller.clear();
    widget.onSend(text);
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.white100,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.askingAbout != null)
              AskingAboutCard(
                productId: widget.askingAbout!,
                onDrop: widget.onDropAskingAbout ?? () {},
              ),
            _pill(context),
          ],
        ),
      ),
    );
  }

  Widget _pill(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.base,
        vertical: AppSpacing.sm,
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: EdgeInsets.only(
          left: widget.onPhoto == null ? AppSpacing.md : 0,
        ),
        decoration: BoxDecoration(
          color: AppColors.neutral100,
          border: Border.all(color: AppColors.neutral300),
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          children: [
            if (widget.onPhoto != null)
              Semantics(
                button: true,
                label: 'Add a photo',
                excludeSemantics: true,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  onPressed: widget.onPhoto,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 24,
                    color: AppColors.neutral700,
                  ),
                ),
              ),
            Expanded(
              child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(maxChatBody),
                ],
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamilyBody,
                  fontSize: AppTypography.sizeSm,
                  height: AppTypography.lineHeightSm,
                  color: AppColors.neutral1100,
                ),
                decoration: const InputDecoration(
                  hintText: 'Type your message',
                  hintStyle: TextStyle(
                    fontFamily: AppTypography.fontFamilyBody,
                    fontSize: AppTypography.sizeSm,
                    height: AppTypography.lineHeightSm,
                    color: AppColors.neutral700,
                  ),
                  // The app's input theme fills fields grey, but the pill
                  // around this one is the field (Figma 874:5806).
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) {
                final on = canSendChat(value.text);
                return Semantics(
                  button: true,
                  enabled: on,
                  label: 'Send message',
                  excludeSemantics: true,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: on ? _send : null,
                    icon: Icon(
                      Icons.send_rounded,
                      size: 24,
                      color: on ? AppColors.primary400 : AppColors.neutral600,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
