import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/airdraft_theme.dart';

/// Pressable control that responds immediately on pointer-down (never waits for release)
/// with Emil Kowalski's subtle `scale(0.97)` feedback and synchronized haptic confirmation.
class FluidPressable extends StatefulWidget {
  const FluidPressable({
    super.key,
    required this.onTap,
    required this.child,
    this.pressedScale = 0.97,
    this.haptic = true,
    this.enabled = true,
  });

  final VoidCallback? onTap;
  final Widget child;
  final double pressedScale;
  final bool haptic;
  final bool enabled;

  @override
  State<FluidPressable> createState() => _FluidPressableState();
}

class _FluidPressableState extends State<FluidPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || widget.onTap == null) return;
    if (_pressed != value) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final active = _pressed && widget.enabled;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapCancel: () => _setPressed(false),
      onTapUp: (_) {
        _setPressed(false);
        if (widget.enabled && widget.onTap != null) {
          if (widget.haptic) {
            HapticFeedback.selectionClick();
          }
          widget.onTap!();
        }
      },
      child: AnimatedScale(
        scale: (active && !reducedMotion) ? widget.pressedScale : 1.0,
        duration: reducedMotion ? Duration.zero : AirdraftMotion.press,
        curve: AirdraftMotion.easeOut,
        child: AnimatedOpacity(
          opacity: active ? 0.88 : (widget.enabled ? 1.0 : 0.45),
          duration: AirdraftMotion.press,
          curve: AirdraftMotion.easeOut,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Translucent floating surface (Apple WWDC Materials & Depth):
/// blurred backdrop + bright light-catching 1px hairline border + subtle separation shadow.
class TranslucentChrome extends StatelessWidget {
  const TranslucentChrome({
    super.key,
    required this.child,
    this.borderRadius = 24,
    this.padding = const EdgeInsets.all(6),
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: c.chromeFill,
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(color: c.hairline, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Floating pill segmented control whose thumb glides 1:1 with the PageView swipe
/// and settles smoothly on tap — zero overlapping screens, fully interruptible.
class FluidSegmentedPill extends StatelessWidget {
  const FluidSegmentedPill({
    super.key,
    required this.pageProgress,
    required this.onChanged,
    required this.buildBadgeCount,
  });

  /// Continuous page position in [0.0, 1.0].
  final double pageProgress;
  final ValueChanged<int> onChanged;
  final int buildBadgeCount;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final clamped = pageProgress.clamp(0.0, 1.0);
    final selectedIndex = clamped < 0.5 ? 0 : 1;

    return RepaintBoundary(
      child: TranslucentChrome(
        borderRadius: 28,
        padding: const EdgeInsets.all(5),
        child: SizedBox(
          height: 46,
          width: 248,
          child: Stack(
            children: [
              // Continuous 1:1 thumb aligned directly to PageController scroll progress
              Align(
                alignment: Alignment(clamped * 2.0 - 1.0, 0.0),
                child: FractionallySizedBox(
                  widthFactor: 0.5,
                  heightFactor: 1.0,
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(23),
                      border: Border.all(color: c.hairline),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.07),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: FluidPressable(
                      pressedScale: 0.96,
                      onTap: () => onChanged(0),
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.wifi_tethering_rounded,
                              size: 17,
                              color: Color.lerp(
                                c.inkPrimary,
                                c.inkSecondary,
                                clamped,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Tunnel',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: selectedIndex == 0
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: Color.lerp(
                                  c.inkPrimary,
                                  c.inkSecondary,
                                  clamped,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: FluidPressable(
                      pressedScale: 0.96,
                      onTap: () => onChanged(1),
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.layers_rounded,
                              size: 17,
                              color: Color.lerp(
                                c.inkSecondary,
                                c.inkPrimary,
                                clamped,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Builds',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: selectedIndex == 1
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: Color.lerp(
                                  c.inkSecondary,
                                  c.inkPrimary,
                                  clamped,
                                ),
                              ),
                            ),
                            if (buildBadgeCount > 0) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$buildBadgeCount',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: c.accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
