import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shopscroll_shared/models/ids.dart';
import 'package:shopscroll_shared/theme/app_theme.dart';
import 'package:shopscroll_shared/widgets/app_button.dart';
import 'package:shopscroll_shared/widgets/app_icon.dart';
import 'package:shopscroll_shared/widgets/app_text_field.dart';

import '../../data/models/buyer_report.dart';
import '../../data/models/order.dart';
import '../../data/providers/order_providers.dart';
import '../../data/providers/report_providers.dart';
import '../../data/repositories/repository_providers.dart';
import '../activity/list_states.dart';
import '../seller_products/photo_picker.dart';
import 'report_logic.dart';

/// The "Report a problem" page, opened from the warning icon on the order
/// receipt at `/reports/new/:orderId` (spec 0021, AC-2 to AC-6).
///
/// No Figma frame exists for it (the design only draws the Profile row), so
/// this is a suggested direction built from the order receipt and the seller's
/// report details: one scrolling page with a store picker (only when the order
/// has two or more stores), a checklist of that store's products, a title, a
/// description with a counter, a photo grid and a full width Send button. The
/// picker lists store names only, because an order line carries no store logo.
class ReportFormScreen extends ConsumerStatefulWidget {
  const ReportFormScreen({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<ReportFormScreen> createState() => _ReportFormScreenState();
}

/// One photo on the form. [path] is set once it is uploaded, [failed] while the
/// last upload of it failed (AC-5).
class _Photo {
  _Photo(this.bytes);

  final Uint8List bytes;
  String? path;
  bool failed = false;
}

class _ReportFormScreenState extends ConsumerState<ReportFormScreen> {
  // Made when the form opens: it names the storage folder and makes sending
  // safe to repeat (AC-5).
  final String _reportId = newUuid();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final List<_Photo> _photos = [];
  final Set<String> _lines = {};
  String? _storeId;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  void _pickStore(String id) {
    if (id == _storeId) return;
    setState(() {
      _storeId = id;
      _lines.clear();
    });
  }

  Future<void> _addPhotos() async {
    final left = maxReportPhotos - _photos.length;
    if (left <= 0 || _sending) return;
    final source = await showModalBottomSheet<PhotoSourceChoice>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, PhotoSourceChoice.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, PhotoSourceChoice.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final picked = await ref.read(photoPickerProvider)(source, max: left);
      if (!mounted) return;
      setState(() {
        _photos.addAll(picked.take(left).map(_Photo.new));
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("This photo can't be used.")),
      );
    }
  }

  /// Uploads every photo that is not stored yet, then sends the report. The
  /// report is only created after every upload worked (AC-5).
  Future<void> _send(Order order) async {
    final storeId = _storeId;
    if (storeId == null) return;
    final repository = ref.read(reportRepositoryProvider);
    setState(() {
      _sending = true;
      _error = null;
    });

    var failedPhoto = false;
    for (final photo in _photos) {
      if (photo.path != null) continue;
      try {
        photo.path = await repository.uploadPhoto(
          storeId: storeId,
          reportId: _reportId,
          bytes: photo.bytes,
        );
        photo.failed = false;
      } catch (_) {
        photo.failed = true;
        failedPhoto = true;
      }
    }
    if (!mounted) return;
    if (failedPhoto) {
      setState(() {
        _sending = false;
        _error = reportFailureText(ReportFailure.badAttachments);
      });
      return;
    }

    try {
      await repository.submit(
        reportId: _reportId,
        orderId: order.id,
        storeId: storeId,
        title: _title.text.trim(),
        description: _description.text.trim(),
        orderItemIds: _lines.toList(),
        attachmentPaths: [for (final photo in _photos) photo.path!],
      );
    } on ReportException catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = reportFailureText(error.reason);
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = reportFailureText(ReportFailure.failed);
      });
      return;
    }

    ref.invalidate(myReportsProvider);
    ref.invalidate(orderReportsProvider(order.id));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Report sent')),
    );
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final order = ref.watch(orderByIdProvider(widget.orderId));
    return Scaffold(
      backgroundColor: AppColors.white100,
      body: SafeArea(
        child: Column(
          children: [
            const _FormHeader(),
            Expanded(
              child: order.when(
                loading: () => const ListLoading(),
                error: (error, stackTrace) => ListMessage(
                  "Couldn't load this order.",
                  buttonLabel: 'Try again',
                  onPressed: () =>
                      ref.invalidate(orderByIdProvider(widget.orderId)),
                ),
                data: (order) {
                  if (order == null) {
                    return const ListMessage('Order not found');
                  }
                  final stores = reportStoresOf(order);
                  if (stores.isEmpty) {
                    return const ListMessage("This order can't be reported");
                  }
                  _storeId ??= stores.length == 1 ? stores.first.id : null;
                  return _body(order, stores);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(Order order, List<ReportStore> stores) {
    final storeId = _storeId;
    final lines = storeId == null ? const [] : reportLinesOf(order, storeId);
    final canSend = canSendReport(
      title: _title.text,
      description: _description.text,
      selectedCount: _lines.length,
      sending: _sending,
    );
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.base),
            children: [
              if (stores.length > 1) ...[
                const _Label('Store'),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final store in stores)
                      ChoiceChip(
                        label: Text(store.name),
                        selected: store.id == storeId,
                        onSelected: _sending
                            ? null
                            : (_) => _pickStore(store.id),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              const _Label('Products', required: true),
              if (storeId == null)
                const Text(
                  'Pick a store first.',
                  style: TextStyle(color: AppColors.neutral500),
                )
              else
                for (final line in lines)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _lines.contains(line.id),
                    onChanged: _sending
                        ? null
                        : (checked) => setState(() {
                            checked == true
                                ? _lines.add(line.id)
                                : _lines.remove(line.id);
                          }),
                    title: Text(line.product.title),
                    subtitle: Text('x${line.quantity}'),
                  ),
              const SizedBox(height: AppSpacing.lg),
              const _Label('Title', required: true),
              AppTextField(
                controller: _title,
                hintText: 'What went wrong?',
                enabled: !_sending,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.lg),
              _Label(
                'Description',
                required: true,
                trailing: '${_description.text.length}/$maxReportDescription',
              ),
              AppTextField(
                controller: _description,
                hintText: 'Tell the store what happened',
                maxLines: 5,
                enabled: !_sending,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.lg),
              _Label(
                'Photos',
                trailing: '${_photos.length}/$maxReportPhotos',
              ),
              _PhotoGrid(
                photos: _photos,
                canAdd: _photos.length < maxReportPhotos && !_sending,
                onAdd: _addPhotos,
                onRemove: _sending
                    ? null
                    : (photo) => setState(() => _photos.remove(photo)),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.base),
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.error500),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(AppSpacing.base),
          child: SizedBox(
            width: double.infinity,
            child: AppButton(
              label: _sending
                  ? 'Sending...'
                  : (_photos.any((photo) => photo.failed)
                        ? 'Retry'
                        : 'Send'),
              onPressed: canSend ? () => _send(order) : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _FormHeader extends StatelessWidget {
  const _FormHeader();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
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
            'Report a problem',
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
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.required = false, this.trailing});

  final String text;
  final bool required;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Text(
              required ? '$text *' : text,
              style: const TextStyle(
                fontFamily: AppTypography.fontFamilyDisplay,
                fontSize: AppTypography.sizeSm,
                fontWeight: FontWeight.w600,
                color: AppColors.neutral1100,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: const TextStyle(
                fontSize: AppTypography.sizeXs,
                color: AppColors.neutral500,
              ),
            ),
        ],
      ),
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({
    required this.photos,
    required this.canAdd,
    required this.onAdd,
    required this.onRemove,
  });

  final List<_Photo> photos;
  final bool canAdd;
  final VoidCallback onAdd;
  final ValueChanged<_Photo>? onRemove;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final photo in photos)
          SizedBox(
            width: 88,
            height: 88,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.memory(photo.bytes, fit: BoxFit.cover),
                ),
                if (photo.failed)
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.error500.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'Failed',
                      style: TextStyle(color: AppColors.white100),
                    ),
                  ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Semantics(
                    button: true,
                    label: 'Remove photo',
                    child: InkWell(
                      onTap: onRemove == null ? null : () => onRemove!(photo),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: CircleAvatar(
                          radius: 10,
                          backgroundColor: AppColors.neutral1100,
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: AppColors.white100,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (canAdd)
          Semantics(
            button: true,
            label: 'Add photos',
            child: InkWell(
              onTap: onAdd,
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.neutral300),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: const Icon(
                  Icons.add_a_photo_outlined,
                  color: AppColors.neutral500,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
