import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Single source of truth for all Inkwell motion durations, curves, and
/// spring physics. Never exceed 400ms for UI motion; exits run ~25% faster.
class InkwellDurations {
  const InkwellDurations._();

  static const Duration instant = Duration.zero;
  static const Duration micro = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration fastExit = Duration(milliseconds: 115);
  static const Duration base = Duration(milliseconds: 220);
  static const Duration baseExit = Duration(milliseconds: 160);
  static const Duration slow = Duration(milliseconds: 320);
  static const Duration slowExit = Duration(milliseconds: 230);
  static const Duration reducedFade = Duration(milliseconds: 80);

  /// Stagger step for first-mount list/grid entrances (capped at 8 items).
  static const Duration staggerStep = Duration(milliseconds: 18);
  static const int maxStaggerItems = 8;
}

class InkwellCurves {
  const InkwellCurves._();

  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve decelerate = Cubic(0.0, 0.0, 0.0, 1.0);
  static const Curve accelerate = Cubic(0.3, 0.0, 1.0, 1.0);
  static const Curve emphasized = Cubic(0.16, 1.0, 0.3, 1.0);
}

class InkwellSprings {
  const InkwellSprings._();

  /// Popovers, toggles, pressed release, toolbar docking.
  static const SpringDescription snappy = SpringDescription(
    mass: 0.8,
    stiffness: 520.0,
    damping: 38.0,
  );

  /// Sheets, drawers, horizontal paging, shared-element transitions.
  static const SpringDescription smooth = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 32.0,
  );

  /// Large surfaces only.
  static const SpringDescription gentle = SpringDescription(
    mass: 1.0,
    stiffness: 220.0,
    damping: 28.0,
  );
}

/// Resolves user accessibility motion preference + low-end device heuristic.
class InkwellMotionPrefs {
  final bool reducedMotion;
  final bool isLowEndDevice;

  const InkwellMotionPrefs({
    required this.reducedMotion,
    required this.isLowEndDevice,
  });

  static final int _cpuCores = _readCpuCores();

  static int _readCpuCores() {
    try {
      return Platform.numberOfProcessors;
    } catch (_) {
      return 8;
    }
  }

  static InkwellMotionPrefs of(BuildContext context) {
    final disableAnims = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accessible = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    return InkwellMotionPrefs(
      reducedMotion: disableAnims || accessible,
      isLowEndDevice: _cpuCores <= 4,
    );
  }

  Duration duration(Duration normal, {bool isExit = false}) {
    if (reducedMotion) return InkwellDurations.reducedFade;
    return normal;
  }

  Curve curve(Curve normal) => reducedMotion ? Curves.easeOut : normal;
}

/// Instant pointer-down pressed feedback (`scale 0.96` in 90ms) built strictly
/// with GPU-composited [ScaleTransition] / [Transform.scale] & [Opacity] so it
/// responds on pointerdown without waiting for click completion.
class InkwellPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool enabled;

  const InkwellPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.enabled = true,
  });

  @override
  State<InkwellPressable> createState() => _InkwellPressableState();
}

class _InkwellPressableState extends State<InkwellPressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: InkwellDurations.micro,
      reverseDuration: InkwellDurations.fast,
      value: 0.0,
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _pressDown() {
    if (!widget.enabled) return;
    _ctrl.animateTo(1.0,
        duration: InkwellDurations.micro, curve: InkwellCurves.standard);
  }

  void _release() {
    if (_ctrl.value == 0.0) return;
    _ctrl.animateWith(
      SpringSimulation(
        InkwellSprings.snappy,
        _ctrl.value,
        0.0,
        -2.5,
        tolerance: const Tolerance(distance: 0.008, velocity: 0.08),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = InkwellMotionPrefs.of(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? (_) => _pressDown() : null,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        onLongPress: widget.enabled ? widget.onLongPress : null,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, child) {
            final t = _ctrl.value;
            if (t == 0.0 || prefs.reducedMotion) {
              return child!;
            }
            final scale = 1.0 - (1.0 - widget.pressedScale) * t;
            return Transform.scale(
              scale: scale,
              child: child,
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

/// GPU-composited popover transition (`scale 0.92 -> 1.0`, `opacity 0 -> 1`)
/// originating from the anchored [originAlignment].
class InkwellPopoverMotion extends StatelessWidget {
  final Widget child;
  final Alignment originAlignment;

  const InkwellPopoverMotion({
    super.key,
    required this.child,
    this.originAlignment = Alignment.bottomCenter,
  });

  @override
  Widget build(BuildContext context) {
    final prefs = InkwellMotionPrefs.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: prefs.duration(const Duration(milliseconds: 180)),
      curve: prefs.curve(InkwellCurves.emphasized),
      builder: (_, v, content) {
        if (prefs.reducedMotion) {
          return Opacity(opacity: v, child: content);
        }
        return Opacity(
          opacity: v,
          child: Transform.scale(
            alignment: originAlignment,
            scale: 0.92 + 0.08 * v,
            child: content,
          ),
        );
      },
      child: child,
    );
  }
}

/// Smooth GPU-only staggered entrance for initial library mount (18ms/item, max 8).
class InkwellStaggerEntrance extends StatelessWidget {
  final int index;
  final bool animate;
  final Widget child;

  const InkwellStaggerEntrance({
    super.key,
    required this.index,
    required this.animate,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!animate || index >= InkwellDurations.maxStaggerItems) {
      return child;
    }
    final prefs = InkwellMotionPrefs.of(context);
    if (prefs.reducedMotion) return child;
    final totalMs = InkwellDurations.fast.inMilliseconds +
        index * InkwellDurations.staggerStep.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: totalMs),
      curve: InkwellCurves.decelerate,
      builder: (_, v, content) {
        final delayFrac =
            (index * InkwellDurations.staggerStep.inMilliseconds) / totalMs;
        final t = ((v - delayFrac) / (1.0 - delayFrac)).clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * 10.0),
            child: content,
          ),
        );
      },
      child: child,
    );
  }
}
