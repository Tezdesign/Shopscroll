import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/models/money.dart';
import 'package:shopscroll_shared/models/product.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';

import '../../data/providers/chat_providers.dart';
import '../../data/providers/product_providers.dart';

const double _photoSide = 220;

/// A photo in a bubble (spec 0011, AC-9): the file still on the phone while it
/// sends, otherwise the stored one through a one hour link. A tap opens it full
/// size. A photo that cannot be read shows a grey square.
class ChatPhoto extends ConsumerWidget {
  const ChatPhoto({super.key, this.path, this.bytes});

  final String? path;
  final Uint8List? bytes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = bytes;
    final url = local != null || path == null
        ? null
        : ref.watch(chatImageUrlProvider(path!)).value;

    Widget image(BoxFit fit) {
      if (local != null) return Image.memory(local, fit: fit);
      if (url == null) return const ColoredBox(color: AppColors.neutral200);
      return CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        placeholder: (context, url) =>
            const ColoredBox(color: AppColors.neutral200),
        errorWidget: (context, url, error) =>
            const ColoredBox(color: AppColors.neutral200),
      );
    }

    return Semantics(
      button: true,
      label: 'Photo, open full size',
      excludeSemantics: true,
      onTap: () => _open(context, image),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context, image),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            width: _photoSide,
            height: _photoSide,
            child: image(BoxFit.cover),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context, Widget Function(BoxFit) image) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Dialog.fullscreen(
        backgroundColor: AppColors.neutral1000,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(child: image(BoxFit.contain)),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Semantics(
                  button: true,
                  label: 'Close photo',
                  excludeSemantics: true,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: () => Navigator.of(dialog).pop(),
                    icon: const Icon(Icons.close, color: AppColors.neutral100),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A product in a bubble (spec 0011, AC-10): its live photo, title and price. A
/// tap opens the product. A product that was removed reads "Product
/// unavailable".
class ChatProductCard extends ConsumerWidget {
  const ChatProductCard({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final product = ref.watch(productByIdProvider(productId));
    return product.when(
      loading: () => const _CardShell(child: SizedBox(height: 56)),
      error: (error, stackTrace) => const _Unavailable(),
      data: (p) {
        if (p == null) return const _Unavailable();
        return Semantics(
          button: true,
          label:
              '${p.title}, ${Money.format(p.price, p.currency)}, open product',
          excludeSemantics: true,
          onTap: () => context.push('/product/${p.id}'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.push('/product/${p.id}'),
            child: _CardShell(child: _CardRow(product: p)),
          ),
        );
      },
    );
  }
}

class _CardShell extends StatelessWidget {
  const _CardShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _photoSide,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.neutral100,
        border: Border.all(color: AppColors.neutral300),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: child,
    );
  }
}

class _CardRow extends StatelessWidget {
  const _CardRow({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final url = product.imageUrl;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: SizedBox(
            width: 56,
            height: 56,
            child: url == null
                ? const ColoredBox(color: AppColors.neutral200)
                : CachedNetworkImage(
                    imageUrl: url,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) =>
                        const ColoredBox(color: AppColors.neutral200),
                  ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamilyBody,
                  fontSize: AppTypography.sizeSm,
                  height: AppTypography.lineHeightSm,
                  fontWeight: FontWeight.w600,
                  color: AppColors.neutral1100,
                ),
              ),
              Text(
                Money.format(product.price, product.currency),
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamilyBody,
                  fontSize: AppTypography.sizeXs,
                  height: AppTypography.lineHeightXs,
                  color: AppColors.neutral700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) {
    return const _CardShell(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Text(
          'Product unavailable',
          style: TextStyle(
            fontFamily: AppTypography.fontFamilyBody,
            fontSize: AppTypography.sizeSm,
            height: AppTypography.lineHeightSm,
            color: AppColors.neutral600,
          ),
        ),
      ),
    );
  }
}

/// The "Asking about" card above the message field (spec 0011, AC-10). It goes
/// out with the first message; the X drops it without sending.
class AskingAboutCard extends ConsumerWidget {
  const AskingAboutCard({
    super.key,
    required this.productId,
    required this.onDrop,
  });

  final String productId;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final product = ref.watch(productByIdProvider(productId)).value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.base,
        AppSpacing.sm,
        AppSpacing.base,
        0,
      ),
      child: Container(
        padding: const EdgeInsets.only(left: AppSpacing.sm),
        decoration: BoxDecoration(
          color: AppColors.neutral100,
          border: Border.all(color: AppColors.neutral300),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Asking about',
                      style: TextStyle(
                        fontFamily: AppTypography.fontFamilyBody,
                        fontSize: AppTypography.sizeXs,
                        height: AppTypography.lineHeightXs,
                        color: AppColors.neutral600,
                      ),
                    ),
                    Text(
                      product == null
                          ? 'Product unavailable'
                          : '${product.title} · ${Money.format(product.price, product.currency)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTypography.fontFamilyBody,
                        fontSize: AppTypography.sizeSm,
                        height: AppTypography.lineHeightSm,
                        fontWeight: FontWeight.w600,
                        color: AppColors.neutral1100,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Remove product',
              excludeSemantics: true,
              child: IconButton(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: onDrop,
                icon: const Icon(Icons.close, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
