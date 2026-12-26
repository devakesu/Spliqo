import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Modal dialog allowing the host to visually inspect one or more uploaded
/// receipt pages with smooth pinch-to-zoom, pan, and multi-page swipe.
class ReceiptPreviewDialog extends StatefulWidget {
  const new({
    required this.imageBytes,
    this.title = 'Receipt Inspection',
    this.pages,
    super.key,
  });

  final Uint8List imageBytes;
  final String title;
  final List<Uint8List>? pages;

  static Future<void> show(
    BuildContext context, {
    required Uint8List imageBytes,
    String title = 'Receipt Inspection',
    List<Uint8List>? pages,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => ReceiptPreviewDialog(
        imageBytes: imageBytes,
        title: title,
        pages: pages,
      ),
    );
  }

  @override
  State<ReceiptPreviewDialog> createState() => _ReceiptPreviewDialogState();
}

class _ReceiptPreviewDialogState extends State<ReceiptPreviewDialog> {
  final TransformationController _transformationController =
      TransformationController();
  late final PageController _pageController;
  int _currentPage = 0;

  List<Uint8List> get _effectivePages {
    final supplied = widget.pages;
    if (supplied != null && supplied.isNotEmpty) {
      return supplied;
    }
    return [widget.imageBytes];
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  void _resetZoom() {
    _transformationController.value = Matrix4.identity();
  }

  @override
  void dispose() {
    _transformationController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pages = _effectivePages;
    final isMultiPage = pages.length > 1;

    return Dialog.fullscreen(
      backgroundColor: isDark
          ? AppColors.previewBackdropDark
          : AppColors.previewBackdropLight,
      child: SafeArea(
        child: Column(
          children: [
            // Top App Bar
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: AppColors.white,
                    ),
                    tooltip: 'Close Preview',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      isMultiPage
                          ? '${widget.title} (${_currentPage + 1}/${pages.length})'
                          : widget.title,
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.restart_alt_rounded,
                      color: AppColors.white,
                    ),
                    tooltip: 'Reset Zoom',
                    onPressed: _resetZoom,
                  ),
                ],
              ),
            ),
            const Divider(color: AppColors.previewDivider, height: 1),

            // Zoomable Image / Multi-page Viewer
            Expanded(
              child: isMultiPage
                  ? PageView.builder(
                      controller: _pageController,
                      itemCount: pages.length,
                      onPageChanged: (index) {
                        _resetZoom();
                        setState(() => _currentPage = index);
                      },
                      itemBuilder: (context, index) =>
                          _buildZoomablePage(pages[index]),
                    )
                  : _buildZoomablePage(pages.first),
            ),

            // Bottom Tip Bar
            Container(
              padding: const EdgeInsets.symmetric(
                vertical: AppSpacing.sm,
                horizontal: AppSpacing.md,
              ),
              color: AppColors.previewHintBg,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.pinch_rounded,
                    size: 16,
                    color: AppColors.previewHintFg,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    isMultiPage
                        ? 'Swipe pages or pinch to zoom in on line items'
                        : 'Pinch to zoom in on line items or taxes',
                    style: const TextStyle(
                      color: AppColors.previewHintFg,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildZoomablePage(Uint8List bytes) {
    return Center(
      child: InteractiveViewer(
        transformationController: _transformationController,
        maxScale: 6,
        child: Image.memory(
          bytes,
          errorBuilder: (context, error, stackTrace) {
            return const Center(
              child: Text(
                'Could not render receipt preview.',
                style: TextStyle(color: AppColors.errorRedLight),
              ),
            );
          },
        ),
      ),
    );
  }
}
