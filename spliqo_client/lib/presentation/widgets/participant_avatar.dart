import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

/// Playful, deterministic participant avatar.
///
/// Renders [avatarUrl] when profile photos are available, otherwise falls back
/// to a funny food icon picked deterministically from [seed] so the icon stays
/// stable across rebuilds and Realtime updates.
class ParticipantAvatar extends StatelessWidget {
  const new({
    required this.seed,
    required this.displayName,
    this.avatarUrl,
    this.isHost = false,
    this.radius = 18,
    super.key,
  });

  final String seed;
  final String displayName;
  final String? avatarUrl;
  final bool isHost;
  final double radius;

  static const List<IconData> _foodIcons = <IconData>[
    Icons.local_pizza_rounded,
    Icons.ramen_dining_rounded,
    Icons.lunch_dining_rounded,
    Icons.icecream_rounded,
    Icons.bakery_dining_rounded,
    Icons.local_cafe_rounded,
    Icons.cookie_rounded,
    Icons.cake_rounded,
    Icons.kebab_dining_rounded,
    Icons.egg_alt_rounded,
  ];

  static int _stableHash(String input) {
    var hash = 0;
    for (var i = 0; i < input.length; i++) {
      hash = (hash * 31 + input.codeUnitAt(i)) & 0x7fffffff;
    }
    return hash;
  }

  IconData _pickFoodIcon() {
    final key = seed.isNotEmpty ? seed : displayName;
    return _foodIcons[_stableHash(key) % _foodIcons.length];
  }

  (Color bg, Color fg) _pickPalette(AppSemanticColors colors) {
    if (isHost) {
      return (colors.warningSoftBg, colors.warningFg);
    }
    final palettes = <(Color, Color)>[
      (colors.primarySoftBg, colors.primaryFg),
      (colors.secondarySoftBg, colors.secondaryFg),
      (colors.infoSoftBg, colors.infoFg),
      (colors.tealSoftBg, colors.tealFg),
    ];
    final key = seed.isNotEmpty ? seed : displayName;
    return palettes[_stableHash(key) % palettes.length];
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final url = avatarUrl?.trim();
    final hasUrl = url != null && url.isNotEmpty;
    final (bg, fg) = _pickPalette(colors);
    final iconSize = (radius * 1.12).clamp(11.0, 26.0);

    return Semantics(
      label: displayName.isNotEmpty ? displayName : 'Participant',
      image: true,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: bg,
        backgroundImage: hasUrl ? NetworkImage(url) : null,
        child: hasUrl ? null : Icon(_pickFoodIcon(), size: iconSize, color: fg),
      ),
    );
  }
}
