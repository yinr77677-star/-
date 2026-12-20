import 'package:material_ui/material_ui.dart';

/// A small vector illustration, shared between the welcome rail and dashboard.
class BridgeScene extends StatelessWidget {
  const BridgeScene({super.key, this.mini = false});

  final bool mini;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SuspensionBridge(
            mini,
            Theme.of(context).brightness == Brightness.dark,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _SuspensionBridge extends CustomPainter {
  const _SuspensionBridge(this.mini, this.dark);

  final bool mini;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    Offset at(double x, double y) => Offset(x * w, y * h);
    final sea = Paint();
    for (var i = 0; i < 3; i++) {
      final y = .54 + i * .13;
      final wash = Path()
        ..moveTo(0, y * h)
        ..cubicTo(
          .4 * w,
          (y - .31) * h,
          .65 * w,
          (y + .54 - .11 * i) * h,
          w,
          (y - .12) * h,
        )
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      sea.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xff14c7d4).withValues(alpha: mini ? .03 : .34),
          const Color(0xff1760e0).withValues(alpha: mini ? .065 : .58),
        ],
      ).createShader(Offset.zero & size);
      canvas.drawPath(wash, sea);
    }
    final ink = mini
        ? (dark ? const Color(0xff7daee3) : const Color(0xff3b7cc6)).withValues(
            alpha: .34,
          )
        : Colors.white.withValues(alpha: .94);
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final x in [.19, .81]) {
      canvas.drawLine(
        at(x, .24),
        at(x, .77),
        stroke..strokeWidth = mini ? 2 : 4,
      );
      canvas.drawCircle(
        at(x, .24),
        mini ? 8 : 14,
        Paint()..color = ink.withValues(alpha: .23),
      );
      canvas.drawCircle(at(x, .24), mini ? 3.5 : 6.5, Paint()..color = ink);
    }
    final cable = Path()
      ..moveTo(0, .51 * h)
      ..quadraticBezierTo(.11 * w, .47 * h, .19 * w, .24 * h)
      ..quadraticBezierTo(.5 * w, .8 * h, .81 * w, .24 * h)
      ..quadraticBezierTo(.89 * w, .47 * h, w, .51 * h);
    canvas.drawPath(cable, stroke..strokeWidth = mini ? 1.6 : 3);
    for (var i = 1; i < 10; i++) {
      final t = i / 10;
      final x = .19 + t * .62;
      canvas.drawLine(
        at(x, .24 + 1.12 * t * (1 - t)),
        at(x, .62),
        stroke..strokeWidth = mini ? .8 : 1.4,
      );
    }
    canvas.drawLine(
      at(0, .62),
      at(1, .62),
      stroke..strokeWidth = mini ? 2 : 3.5,
    );
    for (final point in [
      at(.08, .2),
      at(.32, .28),
      at(.65, .12),
      at(.9, .39),
    ]) {
      canvas.drawCircle(
        point,
        mini ? 1.6 : 2.5,
        Paint()..color = ink.withValues(alpha: .46),
      );
    }
  }

  @override
  bool shouldRepaint(_SuspensionBridge oldDelegate) =>
      mini != oldDelegate.mini || dark != oldDelegate.dark;
}
