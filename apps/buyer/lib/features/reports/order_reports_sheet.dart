import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';
import 'package:shopscroll_shared/widgets/app_button.dart';

import '../../data/models/buyer_report.dart';
import 'report_logic.dart';
import 'report_widgets.dart';

/// The sheet the receipt icon opens for an order with two or more stores and an
/// unsolved report (spec 0021, AC-1): this order's reports, and a "New report"
/// button only while a store with no unsolved report remains.
Future<void> showOrderReportsSheet(
  BuildContext context, {
  required String orderId,
  required List<BuyerReport> reports,
  required bool canReportAgain,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.base),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "This order's reports",
              style: TextStyle(
                fontFamily: AppTypography.fontFamilyDisplay,
                fontSize: AppTypography.sizeLg,
                fontWeight: FontWeight.w600,
                color: AppColors.neutral1100,
              ),
            ),
            const SizedBox(height: AppSpacing.base),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: reports.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: AppSpacing.md),
                itemBuilder: (context, index) => BuyerReportCard(
                  report: reports[index],
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    context.push('/profile/reports/${reports[index].id}');
                  },
                ),
              ),
            ),
            if (canReportAgain) ...[
              const SizedBox(height: AppSpacing.base),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'New report',
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    context.push('/reports/new/$orderId');
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Whether a store of the order has no unsolved report yet (the "New report"
/// button of [showOrderReportsSheet]).
bool canReportAgain(List<ReportStore> stores, List<BuyerReport> reports) =>
    storesOpenForReport(stores: stores, reports: reports).isNotEmpty;
