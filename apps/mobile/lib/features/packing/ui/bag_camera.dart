import 'package:material_ui/material_ui.dart';

import '../domain/packing_view.dart';

/// The camera tile on the checklist screen.
///
/// Until the camera lands (mobile plan item 8), it draws an open bag seen
/// from above with a token for each packed unit and for the item in hand.
/// The live camera preview will replace the drawing and keep the chip.
class BagCamera extends StatelessWidget {
  const BagCamera({
    super.key,
    required this.packed,
    required this.scale,
    this.inHand,
  });

  final List<ProductRef> packed;
  final ProductRef? inHand;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final inHand = this.inHand;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18 * s),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          return Stack(
            fit: StackFit.expand,
            children: [
              const CustomPaint(painter: _BagPainter()),
              // Items on the bottom of the bag.
              Positioned(
                left: w * 0.3,
                right: w * 0.2,
                top: h * 0.3,
                bottom: h * 0.22,
                child: Transform.rotate(
                  angle: _bagAngle,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Wrap(
                      spacing: 8 * s,
                      runSpacing: 8 * s,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final product in packed)
                          _ItemToken(product: product, scale: s),
                      ],
                    ),
                  ),
                ),
              ),
              if (inHand != null)
                Positioned(
                  right: w * 0.06,
                  bottom: h * 0.1,
                  child: Transform.rotate(
                    angle: 0.14,
                    child: _ItemToken(
                      key: const Key('in-hand'),
                      product: inHand,
                      scale: s,
                      large: true,
                    ),
                  ),
                ),
              Positioned(left: 12 * s, top: 12 * s, child: _CameraChip(s)),
            ],
          );
        },
      ),
    );
  }
}

const _bagAngle = -0.07;

class _CameraChip extends StatelessWidget {
  const _CameraChip(this.scale);

  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 6 * s),
      decoration: BoxDecoration(
        color: const Color(0xCC3A3A3C),
        borderRadius: BorderRadius.circular(10 * s),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.crop_free_rounded, size: 18 * s, color: Colors.white),
          SizedBox(width: 6 * s),
          Text(
            'Camera',
            style: TextStyle(fontSize: 16 * s, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _ItemToken extends StatelessWidget {
  const _ItemToken({
    super.key,
    required this.product,
    required this.scale,
    this.large = false,
  });

  final ProductRef product;
  final double scale;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final (background, foreground) = _tokenColors(product.category);
    final url = product.imageUrl;
    // One word per line, shrunk to fit, so words never break midway.
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        product.name.toUpperCase().split(' ').join('\n'),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: (large ? 15 : 11) * s,
          fontWeight: FontWeight.w900,
          height: 1.05,
          color: foreground,
        ),
      ),
    );
    return Container(
      width: (large ? 124 : 84) * s,
      height: (large ? 88 : 60) * s,
      padding: EdgeInsets.all(6 * s),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14 * s),
        border: Border.all(color: const Color(0x80FFFFFF), width: 2 * s),
        boxShadow: [
          BoxShadow(
            color: const Color(0x59000000),
            blurRadius: (large ? 16 : 6) * s,
            offset: Offset(0, (large ? 8 : 3) * s),
          ),
        ],
      ),
      child: url == null
          ? label
          : Image.network(url.toString(), errorBuilder: (_, _, _) => label),
    );
  }
}

(Color, Color) _tokenColors(String? category) {
  final c = category?.toLowerCase() ?? '';
  if (c.contains('drink')) return (const Color(0xFFCF2A27), Colors.white);
  if (c.contains('burger')) {
    return (const Color(0xFFF5C542), const Color(0xFF4A2A0A));
  }
  if (c.contains('side')) return (const Color(0xFFE5482D), Colors.white);
  return (const Color(0xFFEDE6DA), const Color(0xFF3B2A1A));
}

/// An open cardboard box seen from above on a grey counter.
class _BagPainter extends CustomPainter {
  const _BagPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFA7ABB0), Color(0xFFE8E5E0)],
        ).createShader(bounds),
    );

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.rotate(_bagAngle);
    final w = size.width * 0.74;
    final h = size.height * 0.84;
    final outer = Rect.fromCenter(center: Offset.zero, width: w, height: h);
    canvas.drawShadow(
      Path()..addRect(outer.shift(const Offset(6, 6))),
      Colors.black,
      12,
      false,
    );
    canvas.drawRect(outer, Paint()..color = const Color(0xFFE6B676));

    final rim = outer.deflate(w * 0.018);
    final floor = Rect.fromLTRB(
      rim.left + w * 0.16,
      rim.top + h * 0.19,
      rim.right - w * 0.1,
      rim.bottom - h * 0.16,
    );
    void wall(List<Offset> points, Color color) => canvas.drawPath(
      Path()..addPolygon(points, true),
      Paint()..color = color,
    );
    wall([
      rim.topLeft,
      rim.topRight,
      floor.topRight,
      floor.topLeft,
    ], const Color(0xFFA56B3A));
    wall([
      rim.topLeft,
      floor.topLeft,
      floor.bottomLeft,
      rim.bottomLeft,
    ], const Color(0xFF8C5629));
    wall([
      rim.topRight,
      rim.bottomRight,
      floor.bottomRight,
      floor.topRight,
    ], const Color(0xFF7B4A22));
    wall([
      rim.bottomLeft,
      floor.bottomLeft,
      floor.bottomRight,
      rim.bottomRight,
    ], const Color(0xFF5F3817));
    canvas.drawRect(
      floor,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF52300F), Color(0xFF9A673C)],
        ).createShader(floor),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BagPainter oldDelegate) => false;
}
