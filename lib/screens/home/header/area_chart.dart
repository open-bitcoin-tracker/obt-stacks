import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../api/api.dart';
import '../../../theme/theme.dart';
import 'chart_spot_cache.dart';
import 'line_morph.dart';
import 'chart_motion.dart';
import 'chart_simplifier.dart';

class AreaChart extends StatefulWidget {
  const AreaChart({
    super.key,
    required this.data,
    required this.windowStartMs,
    required this.windowEndMs,
    required this.color,
    required this.logScale,
    required this.rangeKey,
    required this.onHover,
    this.onMeasure,
    this.selectionEnabled = true,
    this.formatLabel,
    this.showHighLow = false,
  });

  final List<PricePoint> data;
  final int windowStartMs;
  final int windowEndMs;
  final Color color;
  final bool logScale;
  // Opaque identity used only to trigger the zoom tween when the caller
  // switches what time window is being displayed (e.g. 1M → 3M on the price
  // card). Compared via `!=` in
  // didUpdateWidget; the chart never reads any semantics off it.
  final Object rangeKey;
  // The touched point; while two fingers measure, the later of their points.
  final ValueChanged<PricePoint?> onHover;
  // Both points while two fingers touch the chart, null once they no longer do.
  final ValueChanged<PriceSpan?>? onMeasure;
  final bool selectionEnabled;
  // Formats the prices labelled on the chart: the range's start, and its high
  // and low when [showHighLow] is on. Null hides every label.
  final String Function(double price)? formatLabel;
  final bool showHighLow;

  /// Whether the resting dot's waves run. Tests turn this off so frames
  /// settle; the touched dot's waves still run while a point is held.
  @visibleForTesting
  static bool restingWaves = true;

  @override
  State<AreaChart> createState() => _AreaChartState();
}

class _AreaChartState extends State<AreaChart> with TickerProviderStateMixin {
  final ChartSpotCache _spotCache = ChartSpotCache();
  final ChartSimplifier _simplifier = ChartSimplifier();
  final LineMorph _morph = LineMorph();
  List<PricePoint>? _spotsForData;
  late List<ChartSpot> _spots;
  bool? _spotsLogScale;
  late final ChartMotion _motion = ChartMotion(this);
  bool _reduceMotion = false;

  // Index into _spots/data of the point under the user's finger, or null when
  // not touching. Drives both the visual indicator and the
  // onHover callback. Updated from raw pointer events; see the
  // comment in build().
  int? _touchedIndex;

  // The earlier point while two fingers measure; [_touchedIndex] is the later.
  int? _measureIndex;

  // Where each finger is, in the order they landed. The first two count.
  final Map<int, Offset> _fingers = {};

  // Drives the orange ripple that radiates out of the dot, on the touched point
  // or resting on the latest one. Repeats while the chart is shown, unless
  // animations are disabled.
  // Duration of one ring's full 0→1 expansion. Set on the controller in
  // _handleTouch (not only here) so hot reload picks up tweaks — a late final
  // field initializer runs once and won't re-read a changed constant.
  static const Duration _rippleDuration = Duration(milliseconds: 4200);

  late final AnimationController _ripple = AnimationController(
    vsync: this,
    duration: _rippleDuration,
  );

  // Horizontal room kept on each side of the plotted range, so the start dot
  // and the resting live dot show whole.
  static const double insetLeft = 14;
  static const double insetRight = 24;

  // The last labels shown, kept so they can fade out in place while the curve
  // moves or the labels are turned off.
  _ChartLabels? _labels;

  static const Duration _highLowFade = Duration(milliseconds: 250);

  // Pixels kept free under the range's low for its label, which the plot
  // would otherwise clip: the dot, the gap and one line of text.
  static const double _lowLabelRoom = 24;

  // The same above the range's high, whose label would otherwise crowd the
  // range's change, which sits right above the plot.
  static const double _highLabelRoom = 32;

  // How near the high or low, in pixels, a finger lands on it: exact enough
  // aim for one price among hundreds is more than a finger can manage.
  static const double _snapDistance = 12;

  // The chart's size from the last layout, used to reserve the labels' room.
  Size? _plotSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _motion.finish();
    _syncRipple();
    _updateMotion();
  }

  @override
  void dispose() {
    _motion.dispose();
    _ripple.dispose();
    super.dispose();
  }

  void _rebuildCache() {
    final data = widget.data;
    _spots = _spotCache.spotsFor(data, logScale: widget.logScale);
    _spotsForData = data;
    _spotsLogScale = widget.logScale;
  }

  // Min/max y over spots whose x falls inside [startX, endX], with 5% padding.
  // With [topRoom] and [bottomRoom] pixels requested out of [height], the
  // padding grows to keep that much space over the highest point and under the
  // lowest.
  // Spots are sorted by x, so we can scan linearly; lists are small enough.
  (double, double) _windowYFit(
    List<ChartSpot> spots,
    double startX,
    double endX, {
    double topRoom = 0,
    double bottomRoom = 0,
    double? height,
  }) {
    double? minY, maxY;
    for (final s in spots) {
      if (s.x < startX) continue;
      if (s.x > endX) break;
      if (minY == null || s.y < minY) minY = s.y;
      if (maxY == null || s.y > maxY) maxY = s.y;
    }
    if (minY == null || maxY == null) {
      minY = spots.isNotEmpty ? spots.first.y : 0.0;
      maxY = spots.isNotEmpty ? spots.first.y : 1.0;
    }
    if (minY == maxY) maxY = minY + 1;
    final range = maxY - minY;
    if (height == null || height <= (topRoom + bottomRoom) * 2) {
      return (minY - range * 0.05, maxY + range * 0.05);
    }
    // What 5% of the range comes to in pixels, with as much on either side.
    final least = height * 0.05 / 1.1;
    final above = math.max(least, topRoom);
    final below = math.max(least, bottomRoom);
    final valuePerPixel = range / (height - above - below);
    return (minY - below * valuePerPixel, maxY + above * valuePerPixel);
  }

  // The data point nearest a touch position, or null without a plot. Pixels map
  // linearly to the window across the widget's width, less its insets.
  int? _indexAt(Offset localPosition) {
    final width = (context.size?.width ?? 0) - insetLeft - insetRight;
    if (width <= 0 || _spots.isEmpty) return null;
    final ratio = ((localPosition.dx - insetLeft) / width).clamp(0.0, 1.0);
    final span = widget.windowEndMs - widget.windowStartMs;
    final x = widget.windowStartMs + ratio * span;
    final snapped = _extremeNear(x, _snapDistance / width * span);
    if (snapped != null) return snapped;
    // Binary search for the first spot at or right of x; spots are sorted.
    var lo = 0;
    var hi = _spots.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_spots[mid].x < x) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo > 0 && x - _spots[lo - 1].x < _spots[lo].x - x) ? lo - 1 : lo;
  }

  // The labelled high or low closest to [x] and at most [reach] from it.
  int? _extremeNear(double x, double reach) {
    final scene = _motion.destination;
    if (widget.formatLabel == null || scene == null) return null;
    final marks = _findMarks(scene);
    int? nearest;
    for (final index in [marks?.high, marks?.low].nonNulls) {
      final distance = (_spots[index].x - x).abs();
      if (distance > reach) continue;
      if (nearest == null || distance < (_spots[nearest].x - x).abs()) {
        nearest = index;
      }
    }
    return nearest;
  }

  void _moveFinger(PointerEvent event) {
    _fingers[event.pointer] = event.localPosition;
    _handleTouch();
    _syncRipple();
  }

  void _liftFinger(PointerEvent event) {
    _fingers.remove(event.pointer);
    _handleTouch();
    _syncRipple();
  }

  // Shows the indicator on the point under one finger, or on both points under
  // two, and reports them.
  void _handleTouch() {
    if (_fingers.isEmpty ||
        _motion.animating ||
        !widget.selectionEnabled ||
        _motion.scene?.rangeKey != widget.rangeKey) {
      _clearTouch();
      return;
    }
    final touched = _fingers.values.take(2).map(_indexAt).nonNulls.toList()
      ..sort();
    if (touched.isEmpty) return;
    final to = touched.last;
    // Both fingers on one point leave nothing to measure.
    final from = touched.first == to ? null : touched.first;
    if (to == _touchedIndex && from == _measureIndex) return;
    final wasMeasuring = _measureIndex != null;
    setState(() {
      _touchedIndex = to;
      _measureIndex = from;
    });
    final data = widget.data;
    if (to >= data.length) return;
    if (from != null || wasMeasuring) {
      widget.onMeasure?.call(
        from == null ? null : (from: data[from], to: data[to]),
      );
    }
    widget.onHover(data[to]);
  }

  // The dot is always shown, on the touched point or resting on the latest
  // one, so its waves run for as long as the chart is on screen, except under
  // two fingers: neither point is the one to follow.
  bool get _wavesRun =>
      !_reduceMotion &&
      _fingers.length < 2 &&
      (_touchedIndex != null || AreaChart.restingWaves);

  void _syncRipple() {
    if (!_wavesRun) {
      _ripple.stop();
      _ripple.reset();
    } else if (!_ripple.isAnimating) {
      _ripple.duration = _rippleDuration;
      _ripple.repeat();
    }
  }

  void _clearTouch() {
    if (_touchedIndex == null) return;
    final wasMeasuring = _measureIndex != null;
    setState(() {
      _touchedIndex = null;
      _measureIndex = null;
    });
    _syncRipple();
    if (wasMeasuring) widget.onMeasure?.call(null);
    widget.onHover(null);
  }

  // The points to label: the range's start, and its highest and lowest prices
  // (preferring the earliest of equal values), inside the scene's window. Null
  // without a range to label.
  ({int start, int? high, int? low})? _findMarks(ChartScene scene) {
    final spots = scene.spots;
    final data = widget.data;
    if (!identical(spots, _spots) || spots.length != data.length) return null;
    final camera = scene.camera;
    int? start, end, high, low;
    for (var i = 0; i < spots.length; i++) {
      final x = spots[i].x;
      if (x < camera.start) continue;
      if (x > camera.end) break;
      start ??= i;
      end = i;
      if (high == null || data[i].price > data[high].price) high = i;
      if (low == null || data[i].price < data[low].price) low = i;
    }
    if (start == null || end == null || start == end) return null;
    final extremes = widget.showHighLow && high != low;
    return (
      start: start,
      high: extremes ? high : null,
      low: extremes ? low : null,
    );
  }

  // The latest point, where the dot rests when nothing is touched: the point
  // the headline price belongs to. The camera holds still on live ticks, so
  // that point may sit a moment past the window's end.
  ChartSpot? _restingSpot(ChartScene scene) {
    final spots = scene.spots;
    if (spots.isEmpty || spots.last.x < scene.camera.start) return null;
    return spots.last;
  }

  void _updateMotion() {
    if (!identical(_spotsForData, widget.data) ||
        _spotsLogScale != widget.logScale) {
      _rebuildCache();
    }
    // Empty incoming ranges leave the outgoing scene intact while loading.
    if (widget.data.length < 2) return;
    final start = widget.windowStartMs.toDouble();
    final end = widget.windowEndMs.toDouble();
    final (bottom, top) = _windowYFit(
      _spots,
      start,
      end,
      topRoom: widget.formatLabel != null ? _highLabelRoom : 0,
      bottomRoom: widget.formatLabel != null ? _lowLabelRoom : 0,
      height: _plotSize?.height,
    );
    _motion.update(
      ChartScene(
        spots: _spots,
        camera: ChartCamera(start, end, bottom, top),
        logScale: widget.logScale,
        rangeKey: widget.rangeKey,
      ),
      immediate: _reduceMotion,
    );
  }

  @override
  void didUpdateWidget(covariant AreaChart old) {
    super.didUpdateWidget(old);
    if (old.rangeKey != widget.rangeKey ||
        old.logScale != widget.logScale ||
        !widget.selectionEnabled) {
      _clearTouch();
    }
    _updateMotion();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.color;

    // Scrubbing deliberately avoids gesture recognizers, which can lose a drag
    // to an ancestor scrollable. The Listener reads raw pointer events (which
    // bypass the gesture arena entirely, so nobody can steal them) and maps
    // the finger to the nearest data point.
    // The no-op drag recognizer pair below stays purely as an arena spoiler:
    // it claims drags that start on the chart so ancestor scrollables (the
    // vertical CustomScrollView) don't scroll the page while the user scrubs.
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _moveFinger,
      onPointerMove: _moveFinger,
      onPointerUp: _liftFinger,
      onPointerCancel: _liftFinger,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          VerticalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                VerticalDragGestureRecognizer
              >(() => VerticalDragGestureRecognizer(), (instance) {
                // No callbacks: just an arena spoiler against ancestor vertical
                // scrolls that would otherwise grab pointers over the chart.
              }),
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(() => HorizontalDragGestureRecognizer(), (instance) {
                // No callbacks: arena spoiler against any ancestor horizontal
                // scroll.
              }),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            if (size.isFinite && size != _plotSize) {
              _plotSize = size;
              // The room kept free is in pixels, so the fit follows size.
              _updateMotion();
            }
            return _buildPlot(context, cs, color, constraints.maxWidth);
          },
        ),
      ),
    );
  }

  Widget _buildPlot(
    BuildContext context,
    ColorScheme cs,
    Color color,
    double width,
  ) {
    return AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final scene = _motion.scene;
        if (scene == null) return const SizedBox.shrink();
        final camera = scene.camera;
        final minX = camera.start;
        final maxX = camera.end;
        final minY = camera.bottom;
        final maxY = camera.top;
        final spots = scene.spots;
        // Value-space coordinates of the touched point, used to position its
        // dot and waves. Null when not
        // scrubbing or the index is out of range for the current curve.
        final selectedIndex = _motion.animating || !widget.selectionEnabled
            ? null
            : _touchedIndex;
        final touched = switch (selectedIndex) {
          final i? when i < spots.length => spots[i],
          _ => null,
        };
        final measureIndex = switch (_measureIndex) {
          final i? when touched != null && i < spots.length => i,
          _ => null,
        };
        final measured = measureIndex == null ? null : spots[measureIndex];
        final format = widget.formatLabel;
        final settled = !_motion.animating && scene.rangeKey == widget.rangeKey;
        // Only worked out when needed: at rest, and once per zoom.
        late final marks = format == null
            ? null
            : _findMarks(_motion.destination!);
        // Two measured points are enough to read; more prices would only compete.
        final labelled = settled && measureIndex == null && marks != null;
        if (labelled) {
          String textAt(int? index) =>
              index == null ? '' : format!(widget.data[index].price);
          _labels = _ChartLabels(
            camera: camera,
            spots: spots,
            start: marks.start,
            startText: textAt(marks.start),
            high: marks.high,
            low: marks.low,
            highText: textAt(marks.high),
            lowText: textAt(marks.low),
          );
        }
        final shownLabels = _labels;
        // The dot sits on the touched point, or rests on the latest one; it
        // waits while the curve moves so it never trails behind it.
        final dotSpot =
            touched ??
            (settled && widget.selectionEnabled ? _restingSpot(scene) : null);
        // While that dot is away, a small one keeps the latest point marked.
        final latest = touched == null ? null : _restingSpot(scene);
        final screenHeight = MediaQuery.sizeOf(context).height;
        final shownIndex = touched == null ? null : selectedIndex;
        final plotWidth = width - insetLeft - insetRight;
        // The line a range rests on: from its first price to its last, never
        // the ones before it.
        List<ChartSpot> settle(ChartScene destination) {
          final spots = destination.spots;
          final camera = destination.camera;
          var (first, last) = _visibleSpan(spots, camera.start, camera.end);
          if (spots[first].x < camera.start && first < last) first++;
          return [
            for (final i in SplayTreeSet.of([
              first,
              ..._simplifier.indicesFor(
                spots,
                span: camera.span,
                width: plotWidth,
              ),
              // Every point with a dot stays on the line.
              ?marks?.high,
              ?marks?.low,
              ?measureIndex,
              ?shownIndex,
              last,
            ]))
              if (i >= first && i <= last) spots[i],
          ];
        }

        final chart = AreaChartPlot(
          spots: spots,
          line: _morph.next(_motion, settle),
          camera: camera,
          color: color,
          selectedIndex: shownIndex,
          measureIndex: measureIndex,
          indicatorColor: cs.onSurfaceVariant,
          screenHeight: screenHeight,
        );
        // The ripple needs both the value→pixel mapping (this frame's
        // min/max, the box size) and a clock independent of the zoom tween,
        // so it rides on _ripple via its own AnimatedBuilder and paints on
        // top of the chart. RepaintBoundary keeps the pulsing repaints from
        // dirtying the chart layer.
        return Opacity(
          opacity: _motion.opacity,
          child: ClipRect(
            clipper: _PlotClipper(screenHeight),
            child: Padding(
              padding: const EdgeInsets.only(
                left: insetLeft,
                right: insetRight,
              ),
              child: Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  // The curve stops at both of the plot's sides; only the dots
                  // and their waves reach into the insets. It may still rise
                  // behind the price.
                  ClipRect(
                    clipper: _PlotClipper(
                      screenHeight,
                      capRoom: AreaChartPlot.lineWidth / 2,
                    ),
                    child: chart,
                  ),
                  if (shownLabels != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: labelled ? 1 : 0,
                          duration: _reduceMotion
                              ? Duration.zero
                              : _highLowFade,
                          curve: Curves.easeOut,
                          child: CustomPaint(
                            painter: _LabelsPainter(
                              labels: shownLabels,
                              color: context.palette.bitcoinOrangeInk,
                              textStyle: AppTypography.body.copyWith(
                                fontSize: 13,
                                height: 1,
                                color: context.palette.bitcoinOrangeInk,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              textDirection: Directionality.of(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (latest != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _LatestDotPainter(
                            spot: latest,
                            camera: camera,
                            color: color,
                          ),
                        ),
                      ),
                    ),
                  // The measure's earlier point: the same dot, without waves.
                  if (measured != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _RipplePainter(
                            spotX: measured.x,
                            spotY: measured.y,
                            minX: minX,
                            maxX: maxX,
                            minY: minY,
                            maxY: maxY,
                            progress: 0,
                            showRings: false,
                            color: cs.primary,
                            dotFill: Colors.white,
                            dotStroke: color,
                          ),
                        ),
                      ),
                    ),
                  if (dotSpot != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: _ripple,
                            builder: (context, _) => CustomPaint(
                              painter: _RipplePainter(
                                spotX: dotSpot.x,
                                spotY: dotSpot.y,
                                minX: minX,
                                maxX: maxX,
                                minY: minY,
                                maxY: maxY,
                                progress: _ripple.value,
                                showRings: _wavesRun,
                                color: cs.primary,
                                // White, ringed in orange. Matches the website.
                                dotFill: Colors.white,
                                dotStroke: color,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// Clip horizontally and below the plot, while allowing the curve to rise
// behind the price. The header clips that overflow at its own outer boundary.
class _PlotClipper extends CustomClipper<Rect> {
  const _PlotClipper(this.screenHeight, {this.capRoom = 0});
  final double screenHeight;
  // Pixels left of the plot that stay visible, for the line's round end.
  final double capRoom;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-capRoom, -screenHeight, size.width, size.height);

  @override
  bool shouldReclip(_PlotClipper oldClipper) =>
      oldClipper.screenHeight != screenHeight || oldClipper.capRoom != capRoom;
}

// Concentric orange rings expanding out of the selected point on the chart.
// progress is one 0→1 sweep of the repeating ripple controller; we stagger a
// few rings across that phase so there's always a wave mid-flight.
class _RipplePainter extends CustomPainter {
  _RipplePainter({
    required this.spotX,
    required this.spotY,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.progress,
    required this.showRings,
    required this.color,
    required this.dotFill,
    required this.dotStroke,
  });

  // Value-space position of the dot and the visible value window, used to map
  // the spot to a pixel offset the same way the line is drawn.
  final double spotX;
  final double spotY;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final double progress;
  final bool showRings;
  final Color color;
  final Color dotFill;
  final Color dotStroke;

  static const int _ringCount = 3;
  static const double _maxRadius = 26;
  // Rings are clipped outside this disc so none of the ripple shows on top of
  // the dot, which is painted last.
  static const double _dotRadius = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final spanX = maxX - minX;
    final spanY = maxY - minY;
    if (spanX == 0 || spanY == 0) return;
    final dx = (spotX - minX) / spanX * size.width;
    // y is inverted: high value sits near the top of the box.
    final dy = (1 - (spotY - minY) / spanY) * size.height;
    final center = Offset(dx, dy);
    if (showRings) _paintRings(canvas, size, center);
    canvas.drawCircle(center, _dotRadius, Paint()..color = dotFill);
    canvas.drawCircle(
      center,
      _dotRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = AreaChartPlot.lineWidth
        ..color = dotStroke,
    );
  }

  void _paintRings(Canvas canvas, Size size, Offset center) {
    final paint = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < _ringCount; i++) {
      // Each ring is offset in phase so they trail one another; wrap into 0..1.
      final t = (progress + i / _ringCount) % 1.0;
      final radius = t * _maxRadius;
      // The opaque dot painted right after covers everything inside _dotRadius,
      // so skip rings that haven't cleared it (avoids a per-frame clipPath pass).
      if (radius <= _dotRadius) continue;
      // Fade out as the ring grows; ease the alpha so it lingers small and
      // dies off gently at the rim.
      final alpha = (1 - t) * (1 - t);
      if (alpha <= 0.01) continue;
      paint
        ..strokeWidth = 2 * (1 - t) + 0.5
        ..color = color.withValues(alpha: alpha * 0.55);
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) =>
      old.progress != progress ||
      old.spotX != spotX ||
      old.spotY != spotY ||
      old.minX != minX ||
      old.maxX != maxX ||
      old.minY != minY ||
      old.maxY != maxY ||
      old.showRings != showRings ||
      old.color != color ||
      old.dotFill != dotFill ||
      old.dotStroke != dotStroke;
}

// The small dot on the latest point, in the line's colour.
class _LatestDotPainter extends CustomPainter {
  const _LatestDotPainter({
    required this.spot,
    required this.camera,
    required this.color,
  });

  final ChartSpot spot;
  final ChartCamera camera;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final spanX = camera.end - camera.start;
    final spanY = camera.top - camera.bottom;
    if (spanX <= 0 || spanY <= 0) return;
    canvas.drawCircle(
      Offset(
        (spot.x - camera.start) / spanX * size.width,
        (1 - (spot.y - camera.bottom) / spanY) * size.height,
      ),
      _LabelsPainter._dotRadius,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_LatestDotPainter old) =>
      old.spot != spot ||
      old.camera.start != camera.start ||
      old.camera.end != camera.end ||
      old.camera.bottom != camera.bottom ||
      old.camera.top != camera.top ||
      old.color != color;
}

@immutable
class _ChartLabels {
  const _ChartLabels({
    required this.camera,
    required this.spots,
    required this.start,
    required this.startText,
    required this.high,
    required this.low,
    required this.highText,
    required this.lowText,
  });

  // The camera the points were found under, so a fading label stays put.
  final ChartCamera camera;
  // The curve the indices point into; the start label reads the curve just
  // after the start to pick the side it leaves free.
  final List<ChartSpot> spots;
  final int start;
  final String startText;
  // Null when the high and low labels are off.
  final int? high, low;
  final String highText, lowText;

  @override
  bool operator ==(Object other) =>
      other is _ChartLabels &&
      other.camera.start == camera.start &&
      other.camera.end == camera.end &&
      other.camera.bottom == camera.bottom &&
      other.camera.top == camera.top &&
      identical(other.spots, spots) &&
      other.start == start &&
      other.startText == startText &&
      other.high == high &&
      other.low == low &&
      other.highText == highText &&
      other.lowText == lowText;

  @override
  int get hashCode => Object.hash(
    camera.start,
    camera.end,
    camera.bottom,
    camera.top,
    identityHashCode(spots),
    start,
    startText,
    high,
    low,
    highText,
    lowText,
  );
}

// Small dots on the range's start, high and low, each with its price centred
// over or under it and kept at least 8px inside either edge of the plot. The
// high reads above and the low below. The start reads as close to its dot as
// the curve and the other labels leave room for, trying first the side the
// curve leaves free just after it. With no room, or when it sits level with or
// right next to the labelled high or low, whose label already reads about the
// same, the start shows neither price nor dot.
class _LabelsPainter extends CustomPainter {
  const _LabelsPainter({
    required this.labels,
    required this.color,
    required this.textStyle,
    required this.textDirection,
  });

  final _ChartLabels labels;
  final Color color;
  final TextStyle textStyle;
  final TextDirection textDirection;

  static const double _dotRadius = 3.5;
  static const double _gap = 7;
  static const double _edgeInset = 8;
  // How far along the curve the start label looks for the side left free.
  static const double _startLookAhead = 72;
  // Vertical pixels within which the start counts as level with an extreme.
  static const double _startClearance = 16;
  // Vertical pixels within which an extreme less than [_startLookAhead] away
  // sideways counts as next to the start: two prices so close would read as
  // one price shown twice.
  static const double _startNearby = 56;
  // How far from its dot the start label may move to clear the curve, in steps,
  // and the space it keeps from it.
  static const double _startMaxGap = 39;
  static const double _startGapStep = 4;
  static const double _curveClearance = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final camera = labels.camera;
    final spanX = camera.end - camera.start;
    final spanY = camera.top - camera.bottom;
    if (spanX <= 0 || spanY <= 0 || size.isEmpty) return;
    final spots = labels.spots;
    Offset toPixel(int index) => Offset(
      (spots[index].x - camera.start) / spanX * size.width,
      (1 - (spots[index].y - camera.bottom) / spanY) * size.height,
    );
    final dot = Paint()..color = color;

    // Lays out [text] for the point at [index], without painting it.
    (TextPainter, Rect) layoutLabel(
      int index,
      String text,
      bool above, [
      double gap = _gap,
    ]) {
      final point = toPixel(index);
      final painter = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: textDirection,
        maxLines: 1,
      )..layout();
      final maxLeft = size.width - painter.width - _edgeInset;
      final left = maxLeft < _edgeInset
          ? (size.width - painter.width) / 2
          : (point.dx - painter.width / 2).clamp(_edgeInset, maxLeft);
      final top = above ? point.dy - gap - painter.height : point.dy + gap;
      return (painter, Rect.fromLTWH(left, top, painter.width, painter.height));
    }

    final start = labels.start;
    final high = labels.high;
    final low = labels.low;
    final extremeRects = <Rect>[];
    for (final (index, text, above) in [
      if (high != null) (high, labels.highText, true),
      if (low != null) (low, labels.lowText, false),
    ]) {
      canvas.drawCircle(toPixel(index), _dotRadius, dot);
      // When the range opens at its high or low, the start label gives it.
      if (index == start) continue;
      final (painter, rect) = layoutLabel(index, text, above);
      painter.paint(canvas, rect.topLeft);
      painter.dispose();
      extremeRects.add(rect);
    }

    final origin = toPixel(start);
    final near = [high, low].any((index) {
      if (index == null || index == start) return false;
      final point = toPixel(index);
      final dy = (point.dy - origin.dy).abs();
      return dy < _startClearance ||
          (dy < _startNearby && (point.dx - origin.dx).abs() < _startLookAhead);
    });
    if (near) return;
    var rise = 0.0;
    for (var i = start + 1; i < spots.length; i++) {
      final point = toPixel(i);
      if (point.dx - origin.dx > _startLookAhead) break;
      rise += origin.dy - point.dy;
    }
    final above = high == start
        ? true
        : low == start
        ? false
        : rise <= 0;
    // Nothing lies beyond the range's high or low, so there the first spot does.
    final atExtreme = high == start || low == start;

    // Whether the curve runs through [area].
    bool curveCrosses(Rect area) {
      var from = origin;
      for (var i = start + 1; i < spots.length; i++) {
        if (from.dx > area.right) break;
        final to = toPixel(i);
        if (to.dx >= area.left) {
          final width = to.dx - from.dx;
          double yAt(double x) => width <= 0
              ? to.dy
              : from.dy + (to.dy - from.dy) * (x - from.dx) / width;
          // The stretch of this segment within the area's sides.
          final enter = width <= 0
              ? from.dy
              : yAt(math.max(from.dx, area.left));
          final leave = yAt(math.min(to.dx, area.right));
          if (math.max(enter, leave) >= area.top &&
              math.min(enter, leave) <= area.bottom) {
            return true;
          }
        }
        from = to;
      }
      return false;
    }

    for (var gap = _gap; gap <= _startMaxGap; gap += _startGapStep) {
      for (final side in [above, if (!atExtreme) !above]) {
        final (painter, rect) = layoutLabel(start, labels.startText, side, gap);
        final free =
            atExtreme ||
            (rect.top >= 0 &&
                rect.bottom <= size.height &&
                !extremeRects.any((other) => other.overlaps(rect)) &&
                !curveCrosses(rect.inflate(_curveClearance)));
        if (free) {
          canvas.drawCircle(origin, _dotRadius, dot);
          painter.paint(canvas, rect.topLeft);
        }
        painter.dispose();
        if (free) return;
      }
    }
  }

  @override
  bool shouldRepaint(_LabelsPainter old) =>
      old.labels != labels ||
      old.color != color ||
      old.textStyle != textStyle ||
      old.textDirection != textDirection;
}

/// Returns `(first, last)` indices into sorted [spots] covering
/// `[start, end]` plus one neighbor on each side when available.
(int, int) _visibleSpan(List<ChartSpot> spots, double start, double end) {
  final n = spots.length;
  // Last index with spots[i].x < start (clamped to 0).
  var lo = 0;
  var hi = n - 1;
  var first = 0;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (spots[mid].x < start) {
      first = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  // First index with spots[i].x > end (clamped to n - 1).
  lo = first;
  hi = n - 1;
  var last = n - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (spots[mid].x > end) {
      last = mid;
      hi = mid - 1;
    } else {
      lo = mid + 1;
    }
  }
  return (first, last);
}

/// The price line, and the guides through touched points.
class AreaChartPlot extends StatelessWidget {
  const AreaChartPlot({
    super.key,
    required this.spots,
    required this.line,
    required this.camera,
    required this.color,
    required this.selectedIndex,
    required this.measureIndex,
    required this.indicatorColor,
    required this.screenHeight,
  });

  static const double lineWidth = 3;

  final List<ChartSpot> spots;
  // The points the line runs through: some of [spots] at rest, and a blend of
  // two ranges' lines while zooming. See [ChartSimplifier] and [LineMorph].
  final List<ChartSpot> line;
  final ChartCamera camera;
  final Color color;
  final int? selectedIndex;
  // The earlier point while measuring up to [selectedIndex].
  final int? measureIndex;
  final Color indicatorColor;
  final double screenHeight;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _LinePainter(
        spots: spots,
        line: line,
        camera: camera,
        color: color,
        selectedIndex: selectedIndex,
        measureIndex: measureIndex,
        indicatorColor: indicatorColor,
        screenHeight: screenHeight,
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.spots,
    required this.line,
    required this.camera,
    required this.color,
    required this.selectedIndex,
    required this.measureIndex,
    required this.indicatorColor,
    required this.screenHeight,
  });

  final List<ChartSpot> spots;
  // The points the line runs through: some of [spots] at rest, and a blend of
  // two ranges' lines while zooming. See [ChartSimplifier] and [LineMorph].
  final List<ChartSpot> line;
  final ChartCamera camera;
  final Color color;
  final int? selectedIndex;
  // The earlier point while measuring up to [selectedIndex].
  final int? measureIndex;
  final Color indicatorColor;
  final double screenHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final spanX = camera.end - camera.start;
    final spanY = camera.top - camera.bottom;
    if (spanX <= 0 || spanY <= 0 || size.isEmpty || line.length < 2) return;
    double toX(double x) => (x - camera.start) / spanX * size.width;
    double toY(double y) => (1 - (y - camera.bottom) / spanY) * size.height;

    // While zooming in, the rest can lie millions of pixels away.
    final (first, last) = _visibleSpan(line, camera.start, camera.end);
    if (last <= first) return;

    void drawLine(int from, int to, Color lineColor) {
      final path = Path()..moveTo(toX(line[from].x), toY(line[from].y));
      for (var i = from + 1; i <= to; i++) {
        path.lineTo(toX(line[i].x), toY(line[i].y));
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = AreaChartPlot.lineWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true,
      );
    }

    final sel = selectedIndex;
    final from = measureIndex;
    final measuring =
        sel != null && from != null && from < sel && sel < spots.length;
    // Only the stretch the change above describes keeps its full colour: from
    // the touched point until now, or between the two measured ones.
    if (sel != null && sel < spots.length) {
      final dimmed = color.withValues(alpha: 0.35);
      // Touched points carry a dot, so the line has them.
      final start = line.indexOf(spots[measuring ? from : sel]);
      final end = measuring ? line.indexOf(spots[sel]) : last;
      if (first < start) drawLine(first, start, dimmed);
      if (start < end) drawLine(start, end, color);
      if (end < last) drawLine(end, last, dimmed);
    } else {
      drawLine(first, last, color);
    }

    if (sel != null && sel >= 0 && sel < spots.length) {
      _drawGuide(canvas, size, toX(spots[sel].x));
      if (measuring) _drawGuide(canvas, size, toX(spots[from].x));
    }
  }

  // The dashed vertical line through a touched point.
  void _drawGuide(Canvas canvas, Size size, double dx) {
    final dashPaint = Paint()
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        [
          indicatorColor.withValues(alpha: 0),
          indicatorColor,
          indicatorColor,
          indicatorColor.withValues(alpha: 0),
        ],
        const [0.0, 0.15, 0.85, 1.0],
      );
    const dash = 4.0;
    const gap = 4.0;
    final dashPath = Path();
    var y = 0.0;
    while (y < size.height) {
      final endY = math.min(y + dash, size.height);
      dashPath
        ..moveTo(dx, y)
        ..lineTo(dx, endY);
      y += dash + gap;
    }
    canvas.drawPath(dashPath, dashPaint);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      !identical(old.spots, spots) ||
      !listEquals(old.line, line) ||
      old.camera.start != camera.start ||
      old.camera.end != camera.end ||
      old.camera.bottom != camera.bottom ||
      old.camera.top != camera.top ||
      old.color != color ||
      old.selectedIndex != selectedIndex ||
      old.measureIndex != measureIndex ||
      old.indicatorColor != indicatorColor ||
      old.screenHeight != screenHeight;
}
