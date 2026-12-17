import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:media_kit_video/media_kit_video.dart';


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
    this.startRect,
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
  final Rect? startRect;
}

class MiniPlayerState {
  MiniPlayerState._();

  static final ValueNotifier<MiniPlayerSession?> active =
      ValueNotifier<MiniPlayerSession?>(null);

  /// Root-shell Back behaviour, delegated to the floating player because its
  /// transparent route remains above the shell while playback is minimized.
  static VoidCallback? onRootBack;
  static Rect? lastDockedRect;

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
      startRect: current.startRect,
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
  bool _entranceStarted = false;
  MiniPlayerSession? _lastSession;
  final GlobalKey _cardKey = GlobalKey();

  static const _settleDuration = Duration(milliseconds: 320);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MiniPlayerSession?>(
      valueListenable: MiniPlayerState.active,
      builder: (context, session, _) {
        if (session == null) {
          _lastSession = null;
          _dragPosition = null;
          _pinchSurfaceWidth = null;
          _showControls = false;
          _entranceStarted = false;
          return const SizedBox.shrink();
        }
        if (!identical(session, _lastSession)) {
          _lastSession = session;
          _entranceStarted = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && identical(MiniPlayerState.active.value, session)) {
              setState(() => _entranceStarted = true);
            }
          });
        }

        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
        return SafeArea(
          minimum: EdgeInsets.fromLTRB(12, 12, 12, 96 + keyboardInset),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final hostBox = context.findRenderObject();
              final sourceRect = session.startRect != null && hostBox is RenderBox
                  ? (hostBox.globalToLocal(session.startRect!.topLeft) & session.startRect!.size)
                  : null;
              final maxWidth = math.min(
                360.0,
                math.min(constraints.maxWidth, constraints.maxHeight * 16 / 9),
              );
              final minWidth = math.min(144.0, maxWidth);
              final width = math.min(_preferredWidth, maxWidth);
              final height = width * 9 / 16;
              final surfaceWidth = _pinchSurfaceWidth ?? width;
              final surfaceHeight = surfaceWidth * 9 / 16;
              final rtl = Directionality.of(context) == TextDirection.rtl;
              final right = math.max(0.0, constraints.maxWidth - width);
              final bottom = math.max(0.0, constraints.maxHeight - height);
              final corner = Offset(_trailing != rtl ? right : 0, _bottom ? bottom : 0);
              final bottomInset = MediaQuery.paddingOf(context).bottom;
              final dropRoom = math.max(0.0, 96 + keyboardInset - bottomInset - 38);
              final dismissDistance = math.max(
                1.0,
                math.min((height / 2).clamp(48.0, 72.0), dropRoom * .85),
              );

              Offset clampDock(Offset value, double cardWidth, {double extra = 0}) {
                return Offset(
                  value.dx.clamp(0.0, math.max(0.0, constraints.maxWidth - cardWidth)).toDouble(),
                  value.dy.clamp(
                    0.0,
                    math.max(0.0, constraints.maxHeight - cardWidth * 9 / 16) + extra,
                  ).toDouble(),
                );
              }

              final position = clampDock(
                _dragPosition ?? corner,
                width,
                extra: _pinchSurfaceWidth == null ? dropRoom : 0,
              );
              final draggedBelow = _pinchSurfaceWidth == null
                  ? math.max(0.0, position.dy - bottom)
                  : 0.0;
              final pull = (draggedBelow / dismissDistance).clamp(0.0, 1.0).toDouble();
              final canDismiss = dropRoom > 0 && draggedBelow >= dismissDistance;

              void settle() {
                final released = clampDock(_dragPosition ?? corner, width);
                setState(() {
                  _trailing = (released.dx >= (constraints.maxWidth - width) / 2) != rtl;
                  _bottom = released.dy >= (constraints.maxHeight - height) / 2;
                  _dragPosition = null;
                  _pinchSurfaceWidth = null;
                });
              }

              void restorePlayer() {
                final box = _cardKey.currentContext?.findRenderObject();
                if (box is RenderBox && box.hasSize) {
                  MiniPlayerState.lastDockedRect =
                      box.localToGlobal(Offset.zero) & box.size;
                }
                session.onRestore();
              }

              Widget control(IconData icon, String tooltip, VoidCallback onPressed, {double size = 20}) {
                return Semantics(
                  button: true,
                  label: tooltip,
                  child: IconButton(
                    tooltip: tooltip,
                    color: Colors.white,
                    iconSize: size,
                    onPressed: onPressed,
                    icon: Icon(icon),
                  ),
                );
              }

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  if (draggedBelow > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 8 - (96 + keyboardInset),
                      height: 40,
                      child: IgnorePointer(
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: canDismiss
                                  ? Theme.of(context).colorScheme.errorContainer
                                  : Theme.of(context).colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              canDismiss ? 'Lepaskan untuk menutup' : 'Tarik ke bawah untuk menutup',
                              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: canDismiss
                                    ? Theme.of(context).colorScheme.onErrorContainer
                                    : Theme.of(context).colorScheme.onSurface,
                              ),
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
                    left: !_entranceStarted && sourceRect != null ? sourceRect.left : position.dx,
                    top: !_entranceStarted && sourceRect != null ? sourceRect.top : position.dy,
                    width: !_entranceStarted && sourceRect != null ? sourceRect.width : surfaceWidth,
                    height: !_entranceStarted && sourceRect != null ? sourceRect.height : surfaceHeight,
                    child: IgnorePointer(
                      ignoring: !_entranceStarted,
                      child: AnimatedOpacity(
                        opacity: _entranceStarted ? 1 : .01,
                        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        child: Transform.translate(
                          offset: _entranceStarted
                              ? Offset.zero
                              : Offset(_trailing ? 12 : -12, _bottom ? 28 : -28),
                          child: Transform.scale(
                            scale: (1 - .1 * pull) * (_entranceStarted ? 1 : .9),
                            alignment: Alignment(_trailing != rtl ? 1 : -1, _bottom ? 1 : -1),
                            child: Transform.scale(
                              alignment: Alignment.topLeft,
                              scale: surfaceWidth > 0 ? width / surfaceWidth : 1,
                              child: SizedBox(
                                width: surfaceWidth,
                                height: surfaceHeight,
                                child: Material(
                                key: _cardKey,
                                color: Colors.black,
                                elevation: 6,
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
                                      onTap: width < 144
                                          ? restorePlayer
                                          : () => setState(() => _showControls = !_showControls),
                                      onScaleStart: (_) {
                                        final card = _cardKey.currentContext?.findRenderObject();
                                        final host = context.findRenderObject();
                                        final actualPosition = card is RenderBox && host is RenderBox
                                            ? card.localToGlobal(Offset.zero, ancestor: host)
                                            : position;
                                        setState(() {
                                          _showControls = false;
                                          _gestureWidth = width;
                                          _dragPosition = actualPosition;
                                        });
                                      },
                                      onScaleUpdate: (details) {
                                        setState(() {
                                          final currentWidth = math.min(_preferredWidth, maxWidth);
                                          final origin = _dragPosition ?? corner;
                                          if (details.pointerCount < 2) {
                                            _dragPosition = clampDock(
                                              origin + details.focalPointDelta,
                                              currentWidth,
                                              extra: _pinchSurfaceWidth == null ? dropRoom : 0,
                                            );
                                            return;
                                          }
                                          _pinchSurfaceWidth ??= currentWidth;
                                          final nextWidth = (_gestureWidth * details.scale)
                                              .clamp(minWidth, maxWidth)
                                              .toDouble();
                                          final delta = currentWidth - nextWidth;
                                          _preferredWidth = nextWidth;
                                          _dragPosition = clampDock(
                                            origin + Offset(
                                              _trailing != rtl ? delta : 0,
                                              _bottom ? delta * 9 / 16 : 0,
                                            ),
                                            nextWidth,
                                          );
                                        });
                                      },
                                      onScaleEnd: (details) {
                                        final dismiss = _pinchSurfaceWidth == null &&
                                            (canDismiss ||
                                                (draggedBelow > dismissDistance / 2 &&
                                                    details.velocity.pixelsPerSecond.dy > 700));
                                        settle();
                                        if (dismiss) session.onClose();
                                      },
                                    ),
                                    if (_showControls && width >= 144) ...[
                                      const IgnorePointer(
                                        child: ColoredBox(color: Colors.black38),
                                      ),
                                      Align(
                                        alignment: Alignment.topLeft,
                                        child: control(Icons.close_rounded, 'Tutup pemutar', session.onClose),
                                      ),
                                      Align(
                                        alignment: Alignment.topRight,
                                        child: control(Icons.open_in_full_rounded, 'Buka pemutar', restorePlayer),
                                      ),
                                      Center(
                                        child: StreamBuilder<bool>(
                                          stream: session.controller.player.stream.playing,
                                          initialData: session.controller.player.state.playing,
                                          builder: (context, snapshot) {
                                            final playing = snapshot.data ?? false;
                                            return control(
                                              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                              playing ? 'Jeda' : 'Putar',
                                              () {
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
                                    ],
                                  ],
                                ),
                                ),
                              ),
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
  double transformInternal(double t) => _spring.x(t * .32) / _spring.x(.32);
}

