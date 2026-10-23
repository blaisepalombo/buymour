import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import 'motion.dart';

/// Bottom space a tab's content should leave for the floating bar. The
/// Scaffold extends the body behind the bar and reports the bar's height as
/// bottom padding.
double tabBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom;

const floatingTabBarHeight = 64.0;

class FloatingTab {
  const FloatingTab({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final Widget icon;
  final Widget selectedIcon;
}

/// The app's tab bar (#97): a rounded pill that floats above the bottom edge,
/// styled like BuyMour's cards (card color, thin border, soft shadow), with
/// the selected tab's highlight sliding between tabs.
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<FloatingTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Increase Contrast gets a stronger outline.
    final highContrast = MediaQuery.highContrastOf(context);
    final bottomGap = math.max(MediaQuery.viewPaddingOf(context).bottom, 12.0);
    final radius = BorderRadius.circular(floatingTabBarHeight / 2);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomGap),
      // On the web the map is an HTML element; without this, taps on the bar
      // would also reach the map underneath.
      child: PointerInterceptor(
        child: Container(
          key: const Key('floating-tab-bar'),
          height: floatingTabBarHeight,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: radius,
            border: Border.all(
              color: highContrast ? colors.outline : colors.outlineVariant,
              width: highContrast ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.4 : 0.10),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: _TabRow(
              tabs: tabs,
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
            ),
          ),
        ),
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

  final List<FloatingTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count = tabs.length;
    final x = count == 1 ? 0.0 : -1 + 2 * selectedIndex / (count - 1);
    return Stack(
      children: [
        // The selected tab's highlight slides between tabs.
        AnimatedAlign(
          alignment: Alignment(x, 0),
          duration: reduceMotionOf(context) ? Duration.zero : motionMedium,
          curve: motionCurve,
          child: FractionallySizedBox(
            widthFactor: 1 / count,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: DecoratedBox(
                key: const Key('floating-tab-selection'),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(floatingTabBarHeight / 2),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            for (var index = 0; index < count; index++)
              Expanded(
                child: _TabButton(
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

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.tab,
    required this.selected,
    required this.index,
    required this.count,
    required this.onTap,
  });

  final FloatingTab tab;
  final bool selected;
  final int index;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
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
              data: IconThemeData(size: 24, color: foreground),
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
                color: selected
                    ? colors.onSecondaryContainer
                    : colors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
