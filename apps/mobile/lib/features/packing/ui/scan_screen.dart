import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';
import 'packing_parts.dart';

/// Camera on the left with the scan frame, prompt on a dark panel on the
/// right. Shown while waiting for a receipt and while reading one.
class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key, required this.view, required this.scale});

  final ScanView view;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final padding = MediaQuery.paddingOf(context);
    final (title, subtitle) = switch (view) {
      ScanView(reading: true) => (
        'Reading receipt…',
        'Keep the receipt in view',
      ),
      ScanView(afterOrder: true) => (
        'Next order',
        'Place a new receipt beside the bag',
      ),
      _ => ('Scan receipt', 'Place the receipt beside the bag'),
    };
    final receipt = view.reading ? view.receipt : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 51,
          child: _CameraSide(
            receipt: receipt,
            leftInset: padding.left,
            scale: s,
          ),
        ),
        Expanded(
          flex: 49,
          child: ColoredBox(
            color: PackColors.navy,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                48 * s,
                padding.top + 24 * s,
                padding.right + 32 * s,
                padding.bottom + 24 * s,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PackLogo(
                    scale: s,
                    textColor: Colors.white,
                    markColor: PackColors.logoOnDark,
                  ),
                  SizedBox(height: 22 * s),
                  FitText(
                    title,
                    minFontSize: 32 * s,
                    style: TextStyle(
                      fontSize: 72 * s,
                      fontWeight: FontWeight.w800,
                      height: 1.02,
                      letterSpacing: -2,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(height: 20 * s),
                  Text(
                    subtitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 23 * s,
                      height: 1.3,
                      color: PackColors.onNavyMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CameraSide extends StatelessWidget {
  const _CameraSide({
    required this.receipt,
    required this.leftInset,
    required this.scale,
  });

  final ReceiptPreview? receipt;
  final double leftInset;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final receipt = this.receipt;
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF77706A), Color(0xFFB5AC9E), Color(0xFFCBC2B4)],
            ),
          ),
        ),
        // Edge of the bag beside the receipt.
        ClipPath(
          clipper: const _BagEdgeClipper(),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFE9B573), Color(0xFFB67536)],
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            leftInset + 40 * s,
            36 * s,
            56 * s,
            36 * s,
          ),
          child: CustomPaint(
            painter: _ScanFramePainter(scale: s),
            child: Padding(
              padding: EdgeInsets.all(20 * s),
              child: Center(
                child: receipt == null
                    ? Icon(
                        Icons.receipt_long_outlined,
                        key: const Key('receipt-placeholder'),
                        size: 130 * s,
                        color: Colors.white,
                        shadows: const [
                          Shadow(color: Color(0x40000000), blurRadius: 8),
                        ],
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Transform.rotate(
                          angle: -0.045,
                          child: _ReceiptCard(receipt: receipt, scale: s),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BagEdgeClipper extends CustomClipper<Path> {
  const _BagEdgeClipper();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * 0.86, size.height)
    ..lineTo(size.width, size.height * 0.14)
    ..lineTo(size.width, size.height)
    ..close();

  @override
  bool shouldReclip(_BagEdgeClipper oldClipper) => false;
}

/// Four rounded corner brackets around the capture area.
class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter({required this.scale});

  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PackColors.scanFrame
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5 * scale
      ..strokeCap = StrokeCap.round;
    final arm = 34 * scale;
    final r = 12 * scale;
    final w = size.width;
    final h = size.height;
    for (final (x, y, dx, dy) in [
      (0.0, 0.0, 1.0, 1.0),
      (w, 0.0, -1.0, 1.0),
      (0.0, h, 1.0, -1.0),
      (w, h, -1.0, -1.0),
    ]) {
      final path = Path()
        ..moveTo(x, y + dy * arm)
        ..lineTo(x, y + dy * r)
        ..quadraticBezierTo(x, y, x + dx * r, y)
        ..lineTo(x + dx * arm, y);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_ScanFramePainter oldDelegate) =>
      oldDelegate.scale != scale;
}

/// Drawing of the printed receipt, used by the fake demo in place of the
/// camera preview.
class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({required this.receipt, required this.scale});

  static const maxLines = 6;

  final ReceiptPreview receipt;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    const ink = Color(0xFF26262A);
    TextStyle mono(double size, {FontWeight? weight, double spacing = 0}) =>
        TextStyle(
          fontFamily: 'Menlo',
          fontFamilyFallback: const ['Courier New', 'Courier', 'monospace'],
          fontSize: size * s,
          fontWeight: weight,
          letterSpacing: spacing,
          color: ink,
        );
    final lines = receipt.lines;
    return Container(
      width: 270 * s,
      padding: EdgeInsets.fromLTRB(24 * s, 22 * s, 24 * s, 18 * s),
      decoration: BoxDecoration(
        color: const Color(0xFFFBFAF4),
        borderRadius: BorderRadius.circular(3 * s),
        boxShadow: [
          BoxShadow(
            color: const Color(0x55000000),
            blurRadius: 18 * s,
            offset: Offset(4 * s, 10 * s),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            receipt.merchantName.toUpperCase(),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mono(15, spacing: 2),
          ),
          SizedBox(height: 4 * s),
          Text(
            '#${receipt.orderNumber}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 36 * s,
              fontWeight: FontWeight.w800,
              color: ink,
            ),
          ),
          SizedBox(height: 10 * s),
          _DashedRule(scale: s),
          SizedBox(height: 8 * s),
          for (final (name, quantity) in lines.take(maxLines))
            Padding(
              padding: EdgeInsets.symmetric(vertical: 4 * s),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(16),
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  Text('$quantity', style: mono(16)),
                ],
              ),
            ),
          if (lines.length > maxLines)
            Text('+${lines.length - maxLines} more', style: mono(14)),
          SizedBox(height: 8 * s),
          _DashedRule(scale: s),
          SizedBox(height: 14 * s),
          SizedBox(
            height: 36 * s,
            child: CustomPaint(
              painter: _BarcodePainter(seed: receipt.orderNumber.hashCode),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedRule extends StatelessWidget {
  const _DashedRule({required this.scale});

  final double scale;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 1.5 * scale,
    child: CustomPaint(painter: _DashPainter(scale)),
  );
}

class _DashPainter extends CustomPainter {
  const _DashPainter(this.scale);

  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF6E6E72);
    final dash = 5 * scale;
    for (var x = 0.0; x < size.width; x += dash * 1.8) {
      canvas.drawRect(Rect.fromLTWH(x, 0, dash, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter oldDelegate) => oldDelegate.scale != scale;
}

/// Barcode-looking bars, stable for a given order number.
class _BarcodePainter extends CustomPainter {
  const _BarcodePainter({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF1E1E22);
    final unit = size.width / 110;
    var state = seed & 0x7fffffff;
    var x = size.width * 0.04;
    var bar = true;
    while (x < size.width * 0.96) {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      final width = unit * (1 + state % 3);
      if (bar) canvas.drawRect(Rect.fromLTWH(x, 0, width, size.height), paint);
      x += width;
      bar = !bar;
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter oldDelegate) => oldDelegate.seed != seed;
}
