import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';
import 'package:shopscroll_shared/widgets/app_icon.dart';

import '../../data/providers/report_providers.dart';
import '../activity/list_states.dart';
import 'report_widgets.dart';

/// "My reports" at `/profile/reports` (spec 0021, AC-8): the buyer's own
/// reports, newest first, 20 at a time, each opening its read only details.
/// No Figma frame exists beyond the Profile row, so this is a suggested
/// direction: a back header and a list of [BuyerReportCard]s.
class MyReportsScreen extends ConsumerWidget {
  const MyReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reports = ref.watch(myReportsProvider);
    return Scaffold(
      backgroundColor: AppColors.white100,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Align(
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
                  const Text(
                    'My reports',
                    style: TextStyle(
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
            Expanded(
              child: reports.when(
                loading: () => const ListLoading(),
                error: (error, stackTrace) => ListMessage(
                  "Couldn't load your reports",
                  buttonLabel: 'Try again',
                  onPressed: () => ref.invalidate(myReportsProvider),
                ),
                data: (state) {
                  if (state.rows.isEmpty) {
                    return const ListMessage('No reports yet');
                  }
                  return RefreshIndicator(
                    onRefresh: () async => ref.refresh(myReportsProvider.future),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification.metrics.extentAfter < 200) {
                          ref.read(myReportsProvider.notifier).loadMore();
                        }
                        return false;
                      },
                      child: ListView.separated(
                        padding: const EdgeInsets.all(AppSpacing.base),
                        itemCount: state.rows.length + 1,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: AppSpacing.md),
                        itemBuilder: (context, index) {
                          if (index == state.rows.length) {
                            if (state.loadingMore) {
                              return const Padding(
                                padding: EdgeInsets.all(AppSpacing.base),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            if (state.loadMoreFailed) {
                              return TextButton(
                                onPressed: () => ref
                                    .read(myReportsProvider.notifier)
                                    .loadMore(),
                                child: const Text('Try again'),
                              );
                            }
                            return const SizedBox.shrink();
                          }
                          final report = state.rows[index];
                          return BuyerReportCard(
                            report: report,
                            onTap: () =>
                                context.push('/profile/reports/${report.id}'),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
