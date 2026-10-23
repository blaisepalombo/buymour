import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'motion.dart';

/// Developer-only: shows the iPhone glass bar in a local web build so it can
/// be previewed in a browser (`--dart-define=BUYMOUR_PREVIEW_GLASS_BAR=true`).
/// Release scripts never set it.
const previewGlassTabBar = bool.fromEnvironment('BUYMOUR_PREVIEW_GLASS_BAR');

/// iPhone gets a floating glass tab bar to match iOS (#97). Android and the
/// web keep Material's standard navigation bar.
bool useGlassTabBar(BuildContext context) =>
    previewGlassTabBar ||
    (!kIsWeb && Theme.of(context).platform == TargetPlatform.iOS);

/// Bottom space a tab's content should leave for the floating bar. The
/// Scaffold reports the bar's height as bottom padding when the body extends
/// behind it, and zero when a standard bar sits below the body.
double tabBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom;

const glassTabBarHeight = 64.0;

// How opaque the glass tint is. Chosen so the labels and selected icon still
// meet contrast even over a black or white photo behind the bar (see
// test/glass_tab_bar_test.dart).
const glassTintOpacityLight = 0.82;
const glassTintOpacityDark = 0.80;
const glassTintLight = Color(0xFFFFFCF7);
const glassTintDark = Color(0xFF211E1A);

class GlassTab {
  const GlassTab({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final Widget icon;
  final Widget selectedIcon;
}

class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<GlassTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // Increase Contrast swaps the glass for a solid bar.
    final solid = MediaQuery.highContrastOf(context);
    final tint = (dark ? glassTintDark : glassTintLight).withValues(
      alpha: solid ? 1 : (dark ? glassTintOpacityDark : glassTintOpacityLight),
    );
    final edge = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.7);
    final bottomGap = math.max(MediaQuery.viewPaddingOf(context).bottom, 12.0);
    final radius = BorderRadius.circular(glassTabBarHeight / 2);

    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        borderRadius: radius,
        border: Border.all(color: edge, width: 0.8),
        // A soft highlight along the top edge, like light on glass.
        gradient: solid
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: dark ? 0.06 : 0.35),
                  Colors.white.withValues(alpha: 0),
                ],
                stops: const [0, 0.55],
              ),
      ),
      child: _TabRow(
        tabs: tabs,
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
      ),
    );
    if (!solid) {
      surface = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: surface,
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomGap),
      child: Container(
        key: const Key('glass-tab-bar'),
        height: glassTabBarHeight,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: radius, child: surface),
      ),
    );
  }
}

class _TabRow extends StatelessWidget {
  const _TabRow({
    required this.tabs,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<GlassTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final count = tabs.length;
    final x = count == 1 ? 0.0 : -1 + 2 * selectedIndex / (count - 1);
    return Stack(
      children: [
        // The selected tab's glass lozenge slides between tabs.
        AnimatedAlign(
          alignment: Alignment(x, 0),
          duration: reduceMotionOf(context) ? Duration.zero : motionMedium,
          curve: motionCurve,
          child: FractionallySizedBox(
            widthFactor: 1 / count,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: DecoratedBox(
                key: const Key('glass-tab-selection'),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: dark ? 0.22 : 0.13),
                  borderRadius: BorderRadius.circular(glassTabBarHeight / 2),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            for (var index = 0; index < count; index++)
              Expanded(
                child: _GlassTabButton(
                  tab: tabs[index],
                  selected: index == selectedIndex,
                  index: index,
                  count: count,
                  onTap: () => onDestinationSelected(index),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _GlassTabButton extends StatelessWidget {
  const _GlassTabButton({
    required this.tab,
    required this.selected,
    required this.index,
    required this.count,
    required this.onTap,
  });

  final GlassTab tab;
  final bool selected;
  final int index;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: tab.label,
      hint: 'Tab ${index + 1} of $count',
      // The inner parts are merged away, so the tap is announced here.
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconTheme.merge(
              data: IconThemeData(
                size: 24,
                color: selected ? colors.primary : colors.onSurface,
              ),
              child: selected ? tab.selectedIcon : tab.icon,
            ),
            const SizedBox(height: 2),
            Text(
              tab.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(
                context,
              ).clamp(maxScaleFactor: 1.3),
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
