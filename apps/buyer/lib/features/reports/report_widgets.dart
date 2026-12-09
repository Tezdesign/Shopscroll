import 'package:flutter/material.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';

import '../../data/models/buyer_report.dart';
import '../../data/models/store_report.dart';
import '../seller_activity/report_widgets.dart';

const _small = TextStyle(
  fontFamily: AppTypography.fontFamilyBody,
  fontSize: AppTypography.sizeSm,
  height: AppTypography.lineHeightSm,
  color: AppColors.neutral700,
);

/// One report on My reports and in the receipt sheet (spec 0021, AC-8):
/// number, date, badge, title, store, first product and a short description.
/// No Figma frame exists, so it follows the seller's report card.
class BuyerReportCard extends StatelessWidget {
  const BuyerReportCard({super.key, required this.report, required this.onTap});

  final BuyerReport report;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final more = report.itemCount > 1 ? ' and ${report.itemCount - 1} more' : '';
    return Semantics(
      button: true,
      label: '${reportNumberLabel(report.reportNumber)} ${report.title}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.base),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.neutral300),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: AppSpacing.md,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          reportNumberLabel(report.reportNumber),
                          style: _small.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.neutral1100,
                          ),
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
              const SizedBox(height: AppSpacing.sm),
              Text(
                report.title,
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamilyDisplay,
                  fontSize: AppTypography.sizeLg,
                  height: AppTypography.lineHeightLg,
                  fontWeight: FontWeight.w600,
                  color: AppColors.neutral1100,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(report.storeName, style: _small),
              if (report.firstItemTitle != null)
                Text('${report.firstItemTitle}$more', style: _small),
              const SizedBox(height: AppSpacing.sm),
              Text(
                report.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: _small,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
