import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';

/// Entry chooser dialog for Event & Movie Tickets (Scan / Photo / PDF / Manual).
class EventTicketEntryDialog extends StatelessWidget {
  const new({super.key});

  static Future<EventTicketEntryMode?> show(BuildContext context) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<EventTicketEntryMode>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => const SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.md),
            child: EventTicketEntryDialog(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    Widget tile({
      required IconData icon,
      required Color bg,
      required Color fg,
      required Color border,
      required String title,
      required String subtitle,
      required EventTicketEntryMode mode,
    }) {
      return Material(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        child: InkWell(
          borderRadius: AppRadius.roundedLg,
          onTap: () {
            unawaited(HapticFeedbackService.selection());
            Navigator.of(context).pop(mode);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 68),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: AppRadius.roundedMd,
                  ),
                  child: Icon(icon, color: fg, size: 22),
                ),
                const SizedBox(width: AppSpacing.md - 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: fg, size: 20),
              ],
            ),
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: const BoxDecoration(
                      gradient: AppGradients.categoryOthers,
                      borderRadius: AppRadius.roundedMd,
                    ),
                    child: const Icon(
                      Icons.confirmation_number_rounded,
                      color: AppColors.white,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md - 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Split Event & Movie Tickets',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Separates seat tiers, F&B snacks & booking fees.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 22),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md + 4),
              tile(
                icon: Icons.document_scanner_rounded,
                bg: colors.berrySoftBg,
                fg: colors.berryFg,
                border: colors.berryBorder,
                title: 'Scan Booking',
                subtitle: 'Capture printed tickets or booking screens',
                mode: EventTicketEntryMode.scan,
              ),
              const SizedBox(height: AppSpacing.sm),
              tile(
                icon: Icons.photo_library_rounded,
                bg: colors.infoSoftBg,
                fg: colors.infoFg,
                border: colors.infoBorder,
                title: 'Select from Photo',
                subtitle: 'BookMyShow, District or Paytm Insider screenshot',
                mode: EventTicketEntryMode.gallery,
              ),
              const SizedBox(height: AppSpacing.sm),
              tile(
                icon: Icons.picture_as_pdf_rounded,
                bg: colors.warningSoftBg,
                fg: colors.warningFg,
                border: colors.warningBorder,
                title: 'Select PDF',
                subtitle: 'Import e-ticket PDF receipt (up to 8 MB)',
                mode: EventTicketEntryMode.pdf,
              ),
              const SizedBox(height: AppSpacing.sm),
              tile(
                icon: Icons.edit_note_rounded,
                bg: colors.primarySoftBg,
                fg: colors.primaryFg,
                border: colors.primaryBorder,
                title: 'Enter Manually',
                subtitle: 'Add seat tiers, popcorn/addons & fees yourself',
                mode: EventTicketEntryMode.manual,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
