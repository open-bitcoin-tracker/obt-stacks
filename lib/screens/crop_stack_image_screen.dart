import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import '../services/app_haptics.dart';
import '../services/stack_image_service.dart';
import '../theme/theme.dart';

/// Full-screen circular pan/zoom crop step shown between the gallery pick and
/// native downscale/encode. Pops a [NormalizedCropRect] on confirm, or null if
/// the user backs out.
class CropStackImageScreen extends StatefulWidget {
  const CropStackImageScreen({super.key, required this.imageBytes});

  final Uint8List imageBytes;

  @override
  State<CropStackImageScreen> createState() => _CropStackImageScreenState();
}

class _CropStackImageScreenState extends State<CropStackImageScreen> {
  final TransformationController _transform = TransformationController();
  Size? _imageSize;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _decodeDimensions();
  }

  Future<void> _decodeDimensions() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.imageBytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      if (!mounted) return;
      setState(() => _imageSize = size);
    } on Object {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  NormalizedCropRect _computeCropRect({
    required Size viewportSize,
    required Size imageSize,
    required double cropDiameter,
  }) {
    final baseScale = math.max(
      cropDiameter / imageSize.width,
      cropDiameter / imageSize.height,
    );
    final childW = imageSize.width * baseScale;
    final childH = imageSize.height * baseScale;
    final childLeft = (viewportSize.width - childW) / 2;
    final childTop = (viewportSize.height - childH) / 2;

    final circleLeft = (viewportSize.width - cropDiameter) / 2;
    final circleTop = (viewportSize.height - cropDiameter) / 2;

    final inverse = Matrix4.tryInvert(_transform.value) ?? Matrix4.identity();
    final topLeft = MatrixUtils.transformPoint(
      inverse,
      Offset(circleLeft, circleTop),
    );
    final bottomRight = MatrixUtils.transformPoint(
      inverse,
      Offset(circleLeft + cropDiameter, circleTop + cropDiameter),
    );

    final normLeft = ((topLeft.dx - childLeft) / childW).clamp(0.0, 1.0);
    final normTop = ((topLeft.dy - childTop) / childH).clamp(0.0, 1.0);
    final normRight = ((bottomRight.dx - childLeft) / childW).clamp(0.0, 1.0);
    final normBottom = ((bottomRight.dy - childTop) / childH).clamp(0.0, 1.0);

    return NormalizedCropRect(
      left: normLeft,
      top: normTop,
      width: (normRight - normLeft).clamp(0.001, 1.0 - normLeft),
      height: (normBottom - normTop).clamp(0.001, 1.0 - normTop),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final orange = context.palette.bitcoinOrange;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final appBarHeight =
              kToolbarHeight + MediaQuery.paddingOf(context).top;
          final bodySize = Size(
            constraints.maxWidth,
            math.max(0.0, constraints.maxHeight - appBarHeight),
          );
          final cropDiameter = math.max(
            64.0,
            math.min(bodySize.width, bodySize.height) - 48,
          );
          final imageSize = _imageSize;

          return Column(
            children: [
              AppBar(
                backgroundColor: cs.surfaceContainerLow,
                elevation: 0,
                scrolledUnderElevation: 0,
                leading: BackButton(
                  color: cs.onSurfaceVariant,
                  onPressed: () {
                    AppHaptics.light();
                    Navigator.of(context).maybePop<NormalizedCropRect?>(null);
                  },
                ),
                centerTitle: true,
                title: Text(
                  l10n.stackImageCropTitle,
                  style: AppTypography.title.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: imageSize == null
                        ? null
                        : () {
                            AppHaptics.light();
                            final rect = _computeCropRect(
                              viewportSize: bodySize,
                              imageSize: imageSize,
                              cropDiameter: cropDiameter,
                            );
                            Navigator.of(
                              context,
                            ).pop<NormalizedCropRect?>(rect);
                          },
                    child: Text(
                      l10n.stackImageCropConfirm,
                      style: AppTypography.body.copyWith(
                        color: orange,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: SafeArea(
                  top: false,
                  child: _failed
                      ? Center(
                          child: Text(
                            l10n.stackImagePickFailed,
                            style: AppTypography.body.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      : imageSize == null
                      ? const Center(child: CircularProgressIndicator())
                      : _buildCropper(
                          bodySize,
                          imageSize,
                          cropDiameter,
                          orange,
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCropper(
    Size viewportSize,
    Size imageSize,
    double cropDiameter,
    Color borderColor,
  ) {
    final baseScale = math.max(
      cropDiameter / imageSize.width,
      cropDiameter / imageSize.height,
    );
    final childW = imageSize.width * baseScale;
    final childH = imageSize.height * baseScale;
    final extraX = math.max(0.0, (childW - cropDiameter) / 2);
    final extraY = math.max(0.0, (childH - cropDiameter) / 2);

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            transformationController: _transform,
            constrained: false,
            minScale: 1.0,
            maxScale: 5.0,
            boundaryMargin: EdgeInsets.symmetric(
              horizontal: extraX,
              vertical: extraY,
            ),
            child: SizedBox(
              width: viewportSize.width,
              height: viewportSize.height,
              child: Center(
                child: Image.memory(
                  widget.imageBytes,
                  width: childW,
                  height: childH,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: CustomPaint(
              painter: _CircleCropMaskPainter(
                diameter: cropDiameter,
                maskColor: Colors.black.withValues(alpha: 0.5),
                borderColor: borderColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleCropMaskPainter extends CustomPainter {
  const _CircleCropMaskPainter({
    required this.diameter,
    required this.maskColor,
    required this.borderColor,
  });

  final double diameter;
  final Color maskColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = diameter / 2;
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: center, radius: radius))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, Paint()..color = maskColor);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CircleCropMaskPainter old) =>
      old.diameter != diameter ||
      old.maskColor != maskColor ||
      old.borderColor != borderColor;
}
