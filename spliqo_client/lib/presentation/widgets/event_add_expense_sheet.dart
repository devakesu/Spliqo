import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';

enum EventExpenseChoice {
  casualPurchase,
  eventTicket,
  food,
  travelRide,
  travelTransit,
}

/// Sheet shown inside Event Detail so any member can log an expense into the Event.
class EventAddExpenseSheet extends StatelessWidget {
  const new({required this.eventTitle, super.key});

  final String eventTitle;

  static Future<EventExpenseChoice?> show(
    BuildContext context, {
    required String eventTitle,
  }) {
    return showModalBottomSheet<EventExpenseChoice>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EventAddExpenseSheet(eventTitle: eventTitle),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    Widget option({
      required IconData icon,
      required Color bg,
      required Color fg,
      required Color border,
      required String title,
      required String subtitle,
      required EventExpenseChoice choice,
    }) {
      return Material(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        child: InkWell(
          borderRadius: AppRadius.roundedLg,
          onTap: () {
            unawaited(HapticFeedbackService.selection());
            Navigator.of(context).pop(choice);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 62),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: AppRadius.roundedMd,
                  ),
                  child: Icon(icon, color: fg, size: 20),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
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

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(AppSpacing.md),
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: AppRadius.roundedXl,
          border: Border.all(color: colors.border),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add Expense to $eventTitle',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Finalized expenses automatically roll into the event net balance.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              option(
                icon: Icons.shopping_bag_rounded,
                bg: colors.primarySoftBg,
                fg: colors.primaryFg,
                border: colors.primaryBorder,
                title: 'Casual Purchase / Quick Split',
                subtitle: 'Groceries, gifts, Blinkit, split checkout',
                choice: EventExpenseChoice.casualPurchase,
              ),
              const SizedBox(height: AppSpacing.sm),
              option(
                icon: Icons.confirmation_number_rounded,
                bg: colors.berrySoftBg,
                fg: colors.berryFg,
                border: colors.berryBorder,
                title: 'Event & Movie Tickets',
                subtitle: 'Seat tiers, F&B snacks & convenience fees',
                choice: EventExpenseChoice.eventTicket,
              ),
              const SizedBox(height: AppSpacing.sm),
              option(
                icon: Icons.restaurant_rounded,
                bg: colors.secondarySoftBg,
                fg: colors.secondaryFg,
                border: colors.secondaryBorder,
                title: 'Food Bill',
                subtitle: 'Scan or enter itemized restaurant receipt',
                choice: EventExpenseChoice.food,
              ),
              const SizedBox(height: AppSpacing.sm),
              option(
                icon: Icons.local_taxi_rounded,
                bg: colors.tealSoftBg,
                fg: colors.tealFg,
                border: colors.tealBorder,
                title: 'Auto / Taxi / Fuel',
                subtitle: 'Shared segment ride & fuel split',
                choice: EventExpenseChoice.travelRide,
              ),
              const SizedBox(height: AppSpacing.sm),
              option(
                icon: Icons.directions_transit_rounded,
                bg: colors.infoSoftBg,
                fg: colors.infoFg,
                border: colors.infoBorder,
                title: 'Train / Bus / Metro',
                subtitle: 'Group transit tickets & shared fees',
                choice: EventExpenseChoice.travelTransit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
