import 'chart_motion.dart';
import 'chart_spot_cache.dart';

/// Turns the line on screen into the next range's line while the camera zooms.
///
/// Each range draws its own selection of prices. Choosing again on every frame
/// would make the line shake, so a zoom chooses once: both lines keep their
/// points throughout, and only the heights glide from one to the other.
class LineMorph {
  List<ChartSpot> _shown = const [], _from = const [], _to = const [];
  ChartScene? _destination;
  Object? _zoom;

  /// The line to draw on this frame. [settle] gives the visible part of the one
  /// it ends up as at [destination]; a zoom asks again only when that changes.
  List<ChartSpot> next(
    ChartMotion motion,
    List<ChartSpot> Function(ChartScene destination) settle,
  ) {
    // A line that is leaving stays as it is, even halfway through a zoom.
    if (motion.fadingOut) return _shown;
    final zoom = motion.zoom;
    final destination = motion.destination!;
    // A zoom that interrupts another starts from the line as it stands.
    if (zoom != null && !identical(zoom.id, _zoom)) _from = _shown;
    if (zoom == null || !identical(destination, _destination)) {
      _to = settle(destination);
    }
    _zoom = zoom?.id;
    _destination = destination;
    return _shown = zoom == null ? _to : blend(_from, _to, zoom.progress);
  }

  /// The line [t] of the way between two, with a point at every x of either.
  /// Where only one of them has prices, it is followed as it is.
  static List<ChartSpot> blend(
    List<ChartSpot> from,
    List<ChartSpot> to,
    double t,
  ) {
    if (from.isEmpty || t >= 1) return to;
    final line = <ChartSpot>[];
    var i = 0, j = 0;
    while (i < from.length || j < to.length) {
      final x = j == to.length || (i < from.length && from[i].x <= to[j].x)
          ? from[i].x
          : to[j].x;
      final a = _heightAt(from, i, x), b = _heightAt(to, j, x);
      line.add(
        ChartSpot(x, a == null ? b! : (b == null ? a : a + (b - a) * t)),
      );
      while (i < from.length && from[i].x <= x) {
        i++;
      }
      while (j < to.length && to[j].x <= x) {
        j++;
      }
    }
    return line;
  }

  // The line's height at [x], where [next] is its first point not before it.
  static double? _heightAt(List<ChartSpot> line, int next, double x) {
    if (next == line.length) return null;
    final b = line[next];
    if (b.x == x) return b.y;
    if (next == 0) return null;
    final a = line[next - 1];
    return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x);
  }
}
