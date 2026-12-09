import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';
import 'package:shopscroll_shared/widgets/app_icon.dart';

import '../../data/models/buyer_report.dart';
import '../../data/models/store_report.dart';
import '../../data/providers/report_providers.dart';
import '../activity/list_states.dart';
import '../seller_activity/report_widgets.dart';

const _small = TextStyle(
  fontFamily: AppTypography.fontFamilyBody,
  fontSize: AppTypography.sizeSm,
  height: AppTypography.lineHeightSm,
  color: AppColors.neutral700,
);

const _heading = TextStyle(
  fontFamily: AppTypography.fontFamilyDisplay,
  fontSize: AppTypography.sizeLg,
  height: AppTypography.lineHeightLg,
  fontWeight: FontWeight.w600,
  color: AppColors.neutral1100,
);

/// One of the buyer's reports at `/profile/reports/:id` (spec 0021, AC-9), read
/// only: number, date, badge, title, store, products, description, and the
/// photos through signed links valid for one hour (tap one for full size).
/// A resolved report also shows when it was resolved. No Figma frame exists, so
/// it follows the seller's report details page.
class ReportDetailScreen extends ConsumerWidget {
  const ReportDetailScreen({super.key, required this.reportId});

  final String reportId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(myReportDetailProvider(reportId));
    return Scaffold(
      backgroundColor: AppColors.white100,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  button: true,
                  label: 'Back',
                  excludeSemantics: true,
                  onTap: () => context.pop(),
                  child: GestureDetector(
                    onTap: () => context.pop(),
                    behavior: HitTestBehavior.opaque,
                    child: const SizedBox(
                      width: 56,
                      height: 56,
                      child: Center(
                        child: AppIcon(
                          AppIconGlyph.back,
                          color: AppColors.neutral1100,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: detail.when(
                loading: () => const ListLoading(),
                error: (error, stackTrace) => ListMessage(
                  error is ReportException &&
                          error.reason == ReportFailure.notFound
                      ? 'Report not found'
                      : "Couldn't load this report",
                  buttonLabel: 'Try again',
                  onPressed: () =>
                      ref.invalidate(myReportDetailProvider(reportId)),
                ),
                data: (detail) => _Body(detail: detail),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.detail});

  final BuyerReportDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = detail.report;
    final photos = ref.watch(
      reportPhotoUrlsProvider(detail.attachmentPaths.join('\n')),
    );
    final order = report.orderNumber == null
        ? null
        : 'Order #${report.orderNumber.toString().padLeft(6, '0')}';
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.base),
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: AppSpacing.md,
                children: [
                  Text(
                    reportNumberLabel(report.reportNumber),
                    style: _small.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    reportDateLabel(report.createdAt),
                    style: _small.copyWith(color: AppColors.neutral500),
                  ),
                ],
              ),
            ),
            ReportStatusBadge(status: report.status),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          report.title,
          style: const TextStyle(
            fontFamily: AppTypography.fontFamilyDisplay,
            fontSize: AppTypography.sizeXl,
            height: AppTypography.lineHeightXl,
            fontWeight: FontWeight.w600,
            color: AppColors.neutral1000,
          ),
        ),
        if (report.status == StoreReportStatus.resolved &&
            detail.resolvedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              'Resolved on ${reportDateLabel(detail.resolvedAt!)}',
              style: _small.copyWith(color: AppColors.success600),
            ),
          ),
        const SizedBox(height: AppSpacing.xl),
        const Text('Store', style: _heading),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: AppColors.neutral300,
              backgroundImage: report.storeLogoUrl == null
                  ? null
                  : CachedNetworkImageProvider(report.storeLogoUrl!),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(report.storeName, style: _small)),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const Text('Products', style: _heading),
        const SizedBox(height: AppSpacing.sm),
        for (final item in detail.items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: item.imageUrl == null
                        ? const ColoredBox(color: AppColors.neutral300)
                        : CachedNetworkImage(
                            imageUrl: item.imageUrl!,
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) =>
                                const ColoredBox(color: AppColors.neutral300),
                          ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(item.title, style: _small)),
              ],
            ),
          ),
        if (order != null) Text(order, style: _small),
        if (detail.purchasedAt != null)
          Text(
            'Purchase date : ${reportDateLabel(detail.purchasedAt!)}',
            style: _small,
          ),
        const SizedBox(height: AppSpacing.xl),
        const Text('Problem details', style: _heading),
        const SizedBox(height: AppSpacing.sm),
        Text(report.description, style: _small),
        if (detail.attachmentPaths.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xl),
          Text('Photos (${detail.attachmentPaths.length})', style: _heading),
          const SizedBox(height: AppSpacing.sm),
          photos.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stackTrace) => const Text(
              "Couldn't load the photos.",
              style: _small,
            ),
            data: (urls) => Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final url in urls)
                  GestureDetector(
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (context) => Dialog(
                        child: InteractiveViewer(
                          child: CachedNetworkImage(imageUrl: url),
                        ),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: SizedBox(
                        width: 88,
                        height: 88,
                        child: CachedNetworkImage(
                          imageUrl: url,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
