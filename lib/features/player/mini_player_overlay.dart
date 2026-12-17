import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/app_colors.dart';

/// Holds the live playback surface while the user browses the app.
class MiniPlayerSession {
  MiniPlayerSession({
    required this.controller,
    required this.title,
    required this.subtitle,
    required this.onRestore,
    required this.onClose,
    this.onBack,
    this.pageBuilder,
    this.videoBuilder,
  });

  final VideoController controller;
  final String title;
  final String subtitle;
  final VoidCallback onRestore;
  final VoidCallback onClose;
  /// Handles system Back while the player is floating. The player route stays
  /// alive; the route that was underneath it is dismissed instead.
  final VoidCallback? onBack;
  final WidgetBuilder? pageBuilder;
  /// Reuses the exact live Video element when moving between fullscreen and
  /// floating layouts, preserving the native texture instead of recreating it.
  final WidgetBuilder? videoBuilder;
}

class MiniPlayerState {
  MiniPlayerState._();

  static final ValueNotifier<MiniPlayerSession?> active =
      ValueNotifier<MiniPlayerSession?>(null);

  /// Root-shell Back behaviour, delegated to the floating player because its
  /// transparent route remains above the shell while playback is minimized.
  static VoidCallback? onRootBack;

  static void show(MiniPlayerSession session) => active.value = session;

  /// Rebuilds the floating surface without replacing the live PlayerController.
  /// Useful after a Navigator route is removed underneath the overlay: some
  /// Android texture surfaces detach during that transition and need a fresh
  /// Video widget to attach to the same controller again.
  static void refresh() {
    final current = active.value;
    if (current == null) return;
    active.value = MiniPlayerSession(
      controller: current.controller,
      title: current.title,
      subtitle: current.subtitle,
      onRestore: current.onRestore,
      onClose: current.onClose,
      onBack: current.onBack,
      pageBuilder: current.pageBuilder,
      videoBuilder: current.videoBuilder,
    );
  }

  static void clear() => active.value = null;
}


/// A player page route whose modal barrier becomes non-blocking while the
/// player is minimized. The player route stays mounted to preserve playback,
/// but taps and scroll gestures can reach the page underneath it.
class MiniPlayerAwarePageRoute<T> extends PageRouteBuilder<T> {
  MiniPlayerAwarePageRoute({
    required RoutePageBuilder pageBuilder,
    required RouteTransitionsBuilder transitionsBuilder,
    required Duration transitionDuration,
    required Duration reverseTransitionDuration,
  }) : super(
          opaque: false,
          pageBuilder: pageBuilder,
          transitionsBuilder: transitionsBuilder,
          transitionDuration: transitionDuration,
          reverseTransitionDuration: reverseTransitionDuration,
        );

  @override
  Widget buildModalBarrier() {
    final normalBarrier = super.buildModalBarrier();
    return ValueListenableBuilder<MiniPlayerSession?>(
      valueListenable: MiniPlayerState.active,
      builder: (context, session, _) => session != null
          ? const IgnorePointer(child: SizedBox.expand())
          : normalBarrier,
    );
  }
}

/// Floating video surface mounted above the root Navigator.
class MiniPlayerOverlay extends StatefulWidget {
  const MiniPlayerOverlay({super.key});

  @override
  State<MiniPlayerOverlay> createState() => _MiniPlayerOverlayState();
}

class _MiniPlayerOverlayState extends State<MiniPlayerOverlay> {
  bool _trailing = true;
  bool _bottom = true;
  Offset? _dragPosition;
  double _preferredWidth = 216;
  double _gestureWidth = 216;
  double? _pinchSurfaceWidth;
  bool _showControls = false;

  static const _settleDuration = Duration(milliseconds: 320);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MiniPlayerSession?>(
      valueListenable: MiniPlayerState.active,
      builder: (context, session, _) {
        if (session == null) {
          _dragPosition = null;
          _pinchSurfaceWidth = null;
          _showControls = false;
          return const SizedBox.shrink();
        }

        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
        return SafeArea(
          minimum: EdgeInsets.fromLTRB(12, 12, 12, 96 + keyboardInset),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = math.min(
                360.0,
                math.min(
                  constraints.maxWidth,
                  constraints.maxHeight * 16 / 9,
                ),
              );
              final minWidth = math.min(144.0, maxWidth);
              final width = math.min(_preferredWidth, maxWidth);
              final height = width * 9 / 16;
              final surfaceWidth = _pinchSurfaceWidth ?? width;
              final surfaceHeight = surfaceWidth * 9 / 16;
              final right = math.max(0.0, constraints.maxWidth - width);
              final bottom = math.max(0.0, constraints.maxHeight - height);
              final corner = Offset(
                _trailing ? right : 0,
                _bottom ? bottom : 0,
              );
              const maxDrop = 58.0;
              const dismissDistance = 42.0;

              Offset clampPosition(
                Offset offset,
                double cardWidth, {
                double extraBottom = 0,
              }) {
                return Offset(
                  offset.dx.clamp(
                    0.0,
                    math.max(0.0, constraints.maxWidth - cardWidth),
                  ).toDouble(),
                  offset.dy.clamp(
                    0.0,
                    math.max(0.0, constraints.maxHeight - cardWidth * 9 / 16) +
                        extraBottom,
                  ).toDouble(),
                );
              }

              final position = clampPosition(
                _dragPosition ?? corner,
                width,
                extraBottom: maxDrop,
              );
              final pulledDown = math.max(0.0, position.dy - bottom);
              final pull = (pulledDown / dismissDistance).clamp(0.0, 1.0).toDouble();
              final showDismissHint = pulledDown > 0;
              final canDismiss = pulledDown >= dismissDistance;

              void settle() {
                final released = clampPosition(
                  _dragPosition ?? corner,
                  width,
                );
                setState(() {
                  _trailing = released.dx >= (constraints.maxWidth - width) / 2;
                  _bottom = released.dy >= (constraints.maxHeight - height) / 2;
                  _dragPosition = null;
                  _pinchSurfaceWidth = null;
                });
              }

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  if (showDismissHint)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: -48,
                      height: 40,
                      child: IgnorePointer(
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: canDismiss
                                  ? Theme.of(context).colorScheme.errorContainer
                                  : Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              canDismiss ? 'Lepaskan untuk menutup' : 'Tarik ke bawah untuk menutup',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  AnimatedPositioned(
                    duration: !reduceMotion && _dragPosition == null
                        ? _settleDuration
                        : Duration.zero,
                    curve: const _MiniDockSpringCurve(),
                    left: position.dx,
                    top: position.dy,
                    child: Transform.scale(
                      scale: 1 - .1 * pull,
                      child: Transform.scale(
                        alignment: Alignment.topLeft,
                        scale: surfaceWidth > 0 ? width / surfaceWidth : 1,
                        child: SizedBox(
                          width: surfaceWidth,
                          height: surfaceHeight,
                          child: Material(
                            color: Colors.black,
                            elevation: 7,
                            borderRadius: BorderRadius.circular(16),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                IgnorePointer(
                                  child: session.videoBuilder?.call(context) ??
                                      Video(
                                        controller: session.controller,
                                        controls: NoVideoControls,
                                        fit: BoxFit.cover,
                                      ),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(
                                    () => _showControls = !_showControls,
                                  ),
                                  onScaleStart: (_) {
                                    setState(() {
                                      _showControls = false;
                                      _gestureWidth = width;
                                      _dragPosition = position;
                                    });
                                  },
                                  onScaleUpdate: (details) {
                                    setState(() {
                                      final currentWidth = math.min(
                                        _preferredWidth,
                                        maxWidth,
                                      );
                                      final origin = _dragPosition ?? corner;
                                      if (details.pointerCount < 2) {
                                        _dragPosition = clampPosition(
                                          origin + details.focalPointDelta,
                                          currentWidth,
                                          extraBottom: _pinchSurfaceWidth == null
                                              ? maxDrop
                                              : 0,
                                        );
                                        return;
                                      }

                                      _pinchSurfaceWidth ??= currentWidth;
                                      final nextWidth = (_gestureWidth *
                                              details.scale)
                                          .clamp(minWidth, maxWidth)
                                          .toDouble();
                                      final change = currentWidth - nextWidth;
                                      _preferredWidth = nextWidth;
                                      _dragPosition = clampPosition(
                                        origin +
                                            Offset(
                                              _trailing ? change : 0,
                                              _bottom ? change * 9 / 16 : 0,
                                            ),
                                        nextWidth,
                                      );
                                    });
                                  },
                                  onScaleEnd: (details) {
                                    final current = _dragPosition ?? corner;
                                    final draggedBelow = current.dy - bottom;
                                    final dismiss = _pinchSurfaceWidth == null &&
                                        (draggedBelow >= dismissDistance ||
                                            (draggedBelow > dismissDistance / 2 &&
                                                details.velocity.pixelsPerSecond.dy >
                                                    700));
                                    settle();
                                    if (dismiss) session.onClose();
                                  },
                                  child: const SizedBox.expand(),
                                ),
                                if (_showControls && width >= 144) ...[
                                  const IgnorePointer(
                                    child: ColoredBox(color: Colors.black38),
                                  ),
                                  Align(
                                    alignment: Alignment.topLeft,
                                    child: _MiniControlButton(
                                      icon: Icons.close_rounded,
                                      tooltip: 'Tutup pemutar',
                                      onPressed: session.onClose,
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.topRight,
                                    child: _MiniControlButton(
                                      icon: Icons.open_in_full_rounded,
                                      tooltip: 'Buka pemutar',
                                      onPressed: session.onRestore,
                                    ),
                                  ),
                                  Center(
                                    child: StreamBuilder<bool>(
                                      stream: session.controller.player.stream.playing,
                                      initialData: session.controller.player.state.playing,
                                      builder: (context, snapshot) {
                                        final playing = snapshot.data ?? false;
                                        return _MiniControlButton(
                                          icon: playing
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          tooltip: playing ? 'Jeda' : 'Putar',
                                          onPressed: () {
                                            final player = session.controller.player;
                                            if (player.state.playing) {
                                              player.pause();
                                            } else {
                                              player.play();
                                            }
                                          },
                                          size: 32,
                                        );
                                      },
                                    ),
                                  ),
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: _MiniProgressBar(session: session),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _MiniDockSpringCurve extends Curve {
  const _MiniDockSpringCurve();

  static final _spring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 360),
    0,
    1,
    0,
  );

  @override
  double transformInternal(double t) =>
      _spring.x(t * .32) / _spring.x(.32);
}

class _MiniProgressBar extends StatelessWidget {
  const _MiniProgressBar({required this.session});

  final MiniPlayerSession session;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: session.controller.player.stream.position,
      initialData: session.controller.player.state.position,
      builder: (context, positionSnapshot) {
        return StreamBuilder<Duration>(
          stream: session.controller.player.stream.duration,
          initialData: session.controller.player.state.duration,
          builder: (context, durationSnapshot) {
            final duration =
                durationSnapshot.data ?? Duration.zero;
            final position =
                positionSnapshot.data ?? Duration.zero;
            final total = duration.inMilliseconds;
            final progress = total <= 0
                ? 0.0
                : (position.inMilliseconds / total).clamp(0.0, 1.0);
            void seek(Offset local, double width) {
              if (total <= 0 || width <= 0) return;
              final fraction = (local.dx / width).clamp(0.0, 1.0);
              session.controller.player.seek(Duration(
                milliseconds: (fraction * total).round(),
              ));
            }

            return StreamBuilder<bool>(
              stream: session.controller.player.stream.buffering,
              initialData: session.controller.player.state.buffering,
              builder: (context, bufferingSnapshot) {
                final buffering = bufferingSnapshot.data ?? false;
                return LayoutBuilder(
                  builder: (context, constraints) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) =>
                        seek(details.localPosition, constraints.maxWidth),
                    onHorizontalDragUpdate: (details) =>
                        seek(details.localPosition, constraints.maxWidth),
                    child: SizedBox(
                      height: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // No pale full-width remainder track. During
                            // buffering, show a moving accent loading bar.
                            if (buffering)
                              LinearProgressIndicator(
                                minHeight: 3,
                                backgroundColor: Colors.transparent,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  AppColors.accent.withValues(alpha: 0.65),
                                ),
                              ),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: ColoredBox(color: AppColors.accent),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _MiniControlButton extends StatelessWidget {
  const _MiniControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Center(
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}
