import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../theme/theme.dart';

/// One measured point, ready to read.
typedef MeasuredPoint = ({String date, String price});

/// The two points measured on the chart, the earlier on the left like the
/// finger on it, each with its date over its price. Takes the live price's
/// place, so the fingers never cover it and nothing around it moves.
class MeasureReadout extends StatelessWidget {
  const MeasureReadout({super.key, required this.from, required this.to});

  final MeasuredPoint from;
  final MeasuredPoint to;

  // Past this the two would read as unrelated on wide screens.
  static const double _maxWidth = 380;

  static const double _dateSize = 14;
  static const double _priceSize = 26;
  static const double _lineHeight = 1.2;
  static const double _lineGap = 2;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final arrowSize = scaler.scale(30);
    return LayoutBuilder(
      // Large text shrinks to fit the height, all of it together.
      builder: (context, constraints) => SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(_maxWidth, constraints.maxWidth),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(child: _point(cs, scaler, from)),
                // As tall as the prices' line, so it points from one price to the
                // other rather than between the dates.
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: SizedBox(
                    height: scaler.scale(_priceSize) * _lineHeight,
                    child: Center(
                      widthFactor: 1,
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: arrowSize,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                Flexible(child: _point(cs, scaler, to)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _point(ColorScheme cs, TextScaler scaler, MeasuredPoint point) {
    const tabular = [ui.FontFeature.tabularFigures()];
    // Each line keeps its height and shrinks to the width by itself, so a long
    // price leaves its date readable and both prices stay level.
    Widget line(String text, double size, TextStyle style) => SizedBox(
      height: scaler.scale(size) * _lineHeight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          maxLines: 1,
          style: style.copyWith(
            fontSize: size,
            height: _lineHeight,
            fontFeatures: tabular,
          ),
        ),
      ),
    );
    return MergeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(
            point.date,
            _dateSize,
            AppTypography.body.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: _lineGap),
          line(
            point.price,
            _priceSize,
            AppTypography.display.copyWith(
              fontWeight: FontWeight.w700,
              color: cs.onSurface.withValues(alpha: 0.92),
            ),
          ),
        ],
      ),
    );
  }
}
