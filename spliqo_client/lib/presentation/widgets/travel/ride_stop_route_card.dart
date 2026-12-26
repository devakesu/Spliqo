import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/travel/ride_segment_calculator.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';

/// Ordered stop route editor with vertical timeline rail, Photon autocomplete,
/// 3-tier distance mode selector (**Auto Route** | **Manual km** | **Equal Legs**),
/// and tap-to-edit manual kilometer pills between consecutive stops.
class RideStopRouteCard extends StatefulWidget {
  const new({
    required this.stops,
    required this.distanceMode,
    required this.legPricesPaise,
    required this.isFetchingRoute,
    required this.routeDegraded,
    required this.onStopLabelChanged,
    required this.onStopSuggestionSelected,
    required this.onAddStop,
    required this.onRemoveStop,
    required this.onMoveStopUp,
    required this.onMoveStopDown,
    required this.onDistanceModeChanged,
    required this.onLegDistanceChanged,
    required this.onRefreshRoute,
    required this.searchPlaces,
    super.key,
  });

  final List<DraftRideStop> stops;
  final RideDistanceMode distanceMode;
  final List<int?> legPricesPaise;
  final bool isFetchingRoute;
  final bool routeDegraded;
  final void Function(int index, String label) onStopLabelChanged;
  final void Function(int index, PlaceSuggestionModel suggestion)
  onStopSuggestionSelected;
  final VoidCallback onAddStop;
  final void Function(int index) onRemoveStop;
  final void Function(int index) onMoveStopUp;
  final void Function(int index) onMoveStopDown;
  final ValueChanged<RideDistanceMode> onDistanceModeChanged;
  final void Function(int legIndex, int meters) onLegDistanceChanged;
  final VoidCallback onRefreshRoute;
  final Future<List<PlaceSuggestionModel>> Function(String query) searchPlaces;

  @override
  State<RideStopRouteCard> createState() => _RideStopRouteCardState();
}

class _RideStopRouteCardState extends State<RideStopRouteCard> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  final Map<String, FocusNode> _focusNodes = <String, FocusNode>{};
  final List<TextEditingController> _pendingDisposeControllers =
      <TextEditingController>[];
  final List<FocusNode> _pendingDisposeFocusNodes = <FocusNode>[];

  Timer? _searchDebounce;
  String? _activeSearchStopId;
  List<PlaceSuggestionModel> _suggestions = const <PlaceSuggestionModel>[];
  bool _isSearching = false;
  int _searchSeq = 0;

  @override
  void initState() {
    super.initState();
    _syncControllersWithStops();
  }

  @override
  void didUpdateWidget(covariant RideStopRouteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncControllersWithStops();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    for (final c in _pendingDisposeControllers) {
      c.dispose();
    }
    for (final f in _pendingDisposeFocusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _syncControllersWithStops() {
    final activeIds = widget.stops.map((s) => s.localId).toSet();
    for (final stop in widget.stops) {
      final ctrl = _controllers.putIfAbsent(
        stop.localId,
        () => TextEditingController(text: stop.label),
      );
      if (ctrl.text != stop.label) {
        ctrl.value = TextEditingValue(
          text: stop.label,
          selection: TextSelection.collapsed(offset: stop.label.length),
        );
      }
      _focusNodes.putIfAbsent(stop.localId, () {
        final node = FocusNode();
        node.addListener(() {
          if (!mounted) {
            return;
          }
          if (!node.hasFocus && _activeSearchStopId == stop.localId) {
            // Defer clearing so suggestion InkWell taps fire before hide.
            Future<void>.delayed(const Duration(milliseconds: 180), () {
              if (!mounted || _focusNodes[stop.localId] != node) {
                return;
              }
              if (_activeSearchStopId == stop.localId && !node.hasFocus) {
                setState(() {
                  _activeSearchStopId = null;
                  _suggestions = const <PlaceSuggestionModel>[];
                  _isSearching = false;
                });
              }
            });
          }
        });
        return node;
      });
    }

    final removedIds = _controllers.keys
        .where((id) => !activeIds.contains(id))
        .toList();
    if (removedIds.isNotEmpty) {
      for (final id in removedIds) {
        final c = _controllers.remove(id);
        final f = _focusNodes.remove(id);
        if (c != null) {
          _pendingDisposeControllers.add(c);
        }
        if (f != null) {
          _pendingDisposeFocusNodes.add(f);
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        while (_pendingDisposeControllers.isNotEmpty) {
          _pendingDisposeControllers.removeLast().dispose();
        }
        while (_pendingDisposeFocusNodes.isNotEmpty) {
          _pendingDisposeFocusNodes.removeLast().dispose();
        }
      });
    }
  }

  void _onStopTyped(int index, DraftRideStop stop, String value) {
    widget.onStopLabelChanged(index, value);
    _searchDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      setState(() {
        if (_activeSearchStopId == stop.localId) {
          _suggestions = const <PlaceSuggestionModel>[];
          _isSearching = false;
        }
      });
      return;
    }

    setState(() {
      _activeSearchStopId = stop.localId;
      _isSearching = true;
    });
    final seq = ++_searchSeq;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final results = await widget.searchPlaces(trimmed);
        if (!mounted || seq != _searchSeq) {
          return;
        }
        setState(() => _suggestions = results);
      } on Object {
        if (!mounted || seq != _searchSeq) {
          return;
        }
        setState(() => _suggestions = const <PlaceSuggestionModel>[]);
      } finally {
        if (mounted && seq == _searchSeq) {
          setState(() => _isSearching = false);
        }
      }
    });
  }

  Future<void> _openManualLegDistanceDialog(int legIndex) async {
    final stopAfter = widget.stops[legIndex + 1];
    final initial = stopAfter.distanceFromPrevMeters != null
        ? DistanceParser.formatMetersForInput(stopAfter.distanceFromPrevMeters!)
        : '';
    final controller = TextEditingController(text: initial);
    String? errorText;
    final colors = AppSemanticColors.of(context);

    final resultMeters = await showSpliqoDialog<int>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return SpliqoDialog(
              title: 'Leg Distance',
              icon: Icons.straighten_rounded,
              iconColor: colors.infoFg,
              iconBgColor: colors.infoSoftBg,
              iconBorderColor: colors.infoBorder,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    RideSegmentCalculator.formatLegName(
                      widget.stops[legIndex].label.isEmpty
                          ? 'Stop ${legIndex + 1}'
                          : widget.stops[legIndex].label,
                      stopAfter.label.isEmpty
                          ? 'Stop ${legIndex + 2}'
                          : stopAfter.label,
                    ),
                    style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Distance (km)',
                      hintText: 'e.g. 4.2',
                      suffixText: 'km',
                      errorText: errorText,
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.roundedMd,
                      ),
                    ),
                    onChanged: (_) {
                      if (errorText != null) {
                        setDialogState(() => errorText = null);
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text(AppStrings.foodBillCancelCTA),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.oceanBlue,
                    foregroundColor: AppColors.white,
                  ),
                  onPressed: () {
                    final parsed = DistanceParser.parseKmToMeters(
                      controller.text,
                    );
                    if (parsed == null) {
                      setDialogState(
                        () => errorText = 'Enter a valid distance in km.',
                      );
                      return;
                    }
                    Navigator.of(dialogCtx).pop(parsed);
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (resultMeters != null) {
      widget.onLegDistanceChanged(legIndex, resultMeters);
    }
  }

  bool get _hasAllCoords =>
      widget.stops.length >= 2 && widget.stops.every((s) => s.hasCoordinates);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final showDistanceControls = widget.stops.length >= 3;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.route_rounded, color: colors.infoFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  AppStrings.rideRouteTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (widget.isFetchingRoute)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (_hasAllCoords &&
                  widget.distanceMode == RideDistanceMode.autoRoute)
                TextButton.icon(
                  onPressed: widget.onRefreshRoute,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.infoFg,
                    minimumSize: const Size(48, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text(
                    'Route',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < widget.stops.length; i++) ...[
            _buildStopRow(context, i, widget.stops[i], colors, theme),
            if (i < widget.stops.length - 1)
              _buildLegConnector(context, i, colors, theme),
          ],
          if (widget.stops.length < maxRideStops) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('ride_add_stop_btn'),
                onPressed: widget.onAddStop,
                style: TextButton.styleFrom(
                  foregroundColor: colors.infoFg,
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                ),
                icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                label: const Text(
                  AppStrings.rideAddStopCTA,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
          if (showDistanceControls) ...[
            const SizedBox(height: AppSpacing.sm + 2),
            Row(
              children: [
                Expanded(
                  child: _DistanceModeButton(
                    key: const ValueKey('ride_dist_auto_btn'),
                    label: AppStrings.rideDistanceAuto,
                    icon: Icons.alt_route_rounded,
                    selected: widget.distanceMode == RideDistanceMode.autoRoute,
                    activeBg: colors.actionInfoBg,
                    inactiveBg: colors.infoSoftBg,
                    inactiveBorder: colors.infoBorder,
                    inactiveFg: colors.infoFg,
                    onTap: () => widget.onDistanceModeChanged(
                      RideDistanceMode.autoRoute,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: _DistanceModeButton(
                    key: const ValueKey('ride_dist_manual_btn'),
                    label: AppStrings.rideDistanceManual,
                    icon: Icons.straighten_rounded,
                    selected: widget.distanceMode == RideDistanceMode.manual,
                    activeBg: colors.actionPrimaryBg,
                    inactiveBg: colors.primarySoftBg,
                    inactiveBorder: colors.primaryBorder,
                    inactiveFg: colors.primaryFg,
                    onTap: () =>
                        widget.onDistanceModeChanged(RideDistanceMode.manual),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: _DistanceModeButton(
                    key: const ValueKey('ride_dist_equal_btn'),
                    label: AppStrings.rideDistanceEqual,
                    icon: Icons.balance_rounded,
                    selected: widget.distanceMode == RideDistanceMode.equalLegs,
                    activeBg: colors.actionSecondaryBg,
                    inactiveBg: colors.secondarySoftBg,
                    inactiveBorder: colors.secondaryBorder,
                    inactiveFg: colors.secondaryFg,
                    onTap: () => widget.onDistanceModeChanged(
                      RideDistanceMode.equalLegs,
                    ),
                  ),
                ),
              ],
            ),
            if (widget.routeDegraded &&
                widget.distanceMode == RideDistanceMode.autoRoute) ...[
              const SizedBox(height: AppSpacing.xs + 2),
              Text(
                'Auto-route unavailable — tap any leg pill to enter km or switch to Equal Legs.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.warningFg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStopRow(
    BuildContext context,
    int index,
    DraftRideStop stop,
    AppSemanticColors colors,
    ThemeData theme,
  ) {
    final isFirst = index == 0;
    final isLast = index == widget.stops.length - 1;
    final dotColor = isFirst
        ? AppColors.brandPrimary
        : (isLast ? AppColors.terracotta : AppColors.oceanBlue);
    final labelText = isFirst
        ? 'Pickup'
        : (isLast ? 'Destination' : 'Stop ${index + 1}');
    final hintText = isFirst
        ? 'e.g. Indiranagar Metro'
        : (isLast ? 'e.g. Kempegowda Airport' : 'Intermediate drop or pickup');
    final isShowingSuggestions =
        _activeSearchStopId == stop.localId &&
        (_isSearching || _suggestions.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              child: Center(
                child: isLast
                    ? Icon(Icons.location_on_rounded, size: 18, color: dotColor)
                    : Container(
                        width: isFirst ? 12 : 10,
                        height: isFirst ? 12 : 10,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: TextField(
                key: ValueKey('ride_stop_input_$index'),
                controller: _controllers[stop.localId],
                focusNode: _focusNodes[stop.localId],
                textInputAction: isLast
                    ? TextInputAction.done
                    : TextInputAction.next,
                onChanged: (v) => _onStopTyped(index, stop, v),
                decoration: InputDecoration(
                  labelText: labelText,
                  hintText: hintText,
                  isDense: true,
                  suffixIcon: stop.hasCoordinates
                      ? Semantics(
                          label: 'Location pinned for route distance',
                          child: Icon(
                            Icons.gps_fixed_rounded,
                            size: 16,
                            color: colors.successFg,
                          ),
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: AppRadius.roundedMd,
                    borderSide: BorderSide(color: colors.border),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (widget.stops.length > 2)
          Padding(
            padding: const EdgeInsets.only(left: 32),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 0,
              children: [
                if (index > 0)
                  IconButton(
                    tooltip: 'Move stop up',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: Icon(
                      Icons.arrow_upward_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                    onPressed: () => widget.onMoveStopUp(index),
                  ),
                if (!isLast)
                  IconButton(
                    tooltip: 'Move stop down',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: Icon(
                      Icons.arrow_downward_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                    onPressed: () => widget.onMoveStopDown(index),
                  ),
                IconButton(
                  tooltip: 'Remove stop',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: colors.errorFg,
                  ),
                  onPressed: () => widget.onRemoveStop(index),
                ),
              ],
            ),
          ),
        if (isShowingSuggestions)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: AppSpacing.xs),
            child: Container(
              constraints: const BoxConstraints(maxHeight: 200),
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: colors.borderStrong),
              ),
              child: _isSearching
                  ? const Padding(
                      padding: EdgeInsets.all(AppSpacing.sm + 2),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: AppSpacing.sm),
                          Text('Searching places…'),
                        ],
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: colors.border),
                      itemBuilder: (_, sIdx) {
                        final item = _suggestions[sIdx];
                        return InkWell(
                          onTap: () {
                            _focusNodes[stop.localId]?.unfocus();
                            setState(() {
                              _activeSearchStopId = null;
                              _suggestions = const <PlaceSuggestionModel>[];
                              _isSearching = false;
                            });
                            widget.onStopSuggestionSelected(index, item);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm + 4,
                              vertical: AppSpacing.sm,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.label,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: colors.textPrimary,
                                  ),
                                ),
                                if (item.subtitle != null)
                                  Text(
                                    item.subtitle!,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
      ],
    );
  }

  Widget _buildLegConnector(
    BuildContext context,
    int legIndex,
    AppSemanticColors colors,
    ThemeData theme,
  ) {
    final prevStop = widget.stops[legIndex];
    final nextStop = widget.stops[legIndex + 1];
    final pricePaise = legIndex < widget.legPricesPaise.length
        ? widget.legPricesPaise[legIndex]
        : null;
    final meters = nextStop.distanceFromPrevMeters;
    final hasDistance = meters != null && meters > 0;
    final isEqualMode = widget.distanceMode == RideDistanceMode.equalLegs;
    final isManualMode = widget.distanceMode == RideDistanceMode.manual;
    final isAutoMissingCoords =
        widget.distanceMode == RideDistanceMode.autoRoute &&
        widget.stops.length >= 3 &&
        (!prevStop.hasCoordinates || !nextStop.hasCoordinates);

    // Wait until actual distance is resolved in auto-route mode;
    // allow manual "Add km" when 3+ stops lack coordinates or in manual mode.
    final showPill =
        isEqualMode ||
        hasDistance ||
        (isManualMode && widget.stops.length >= 3) ||
        isAutoMissingCoords;
    final String pillText;
    final bool needsDistance;
    if (isEqualMode) {
      pillText = 'Equal leg';
      needsDistance = false;
    } else if (hasDistance) {
      pillText = DistanceParser.formatMeters(meters);
      needsDistance = false;
    } else {
      pillText = 'Add km';
      needsDistance = true;
    }

    final amountSuffix = pricePaise != null
        ? ' · ${CurrencyFormatter.formatPaise(pricePaise)}'
        : '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Center(
              child: Container(
                width: 2,
                height: 28,
                color: colors.borderStrong,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (showPill)
            Material(
              color: needsDistance ? colors.warningSoftBg : colors.infoSoftBg,
              borderRadius: AppRadius.roundedFull,
              child: InkWell(
                key: ValueKey('ride_leg_pill_$legIndex'),
                onTap: isEqualMode
                    ? null
                    : () => _openManualLegDistanceDialog(legIndex),
                borderRadius: AppRadius.roundedFull,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm + 2,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.roundedFull,
                    border: Border.all(
                      color: needsDistance
                          ? colors.warningBorder
                          : colors.infoBorder,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isEqualMode
                            ? Icons.balance_rounded
                            : Icons.straighten_rounded,
                        size: 13,
                        color: needsDistance ? colors.warningFg : colors.infoFg,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$pillText$amountSuffix',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: needsDistance
                              ? colors.warningFg
                              : colors.infoFg,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DistanceModeButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeBg,
    required this.inactiveBg,
    required this.inactiveBorder,
    required this.inactiveFg,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color activeBg;
  final Color inactiveBg;
  final Color inactiveBorder;
  final Color inactiveFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? AppColors.white : inactiveFg;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? activeBg : inactiveBg,
        borderRadius: AppRadius.roundedMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xs + 2,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedMd,
              border: Border.all(
                color: selected ? activeBg : inactiveBorder,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
