import 'package:packcheck/features/packing/domain/engine/observation.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';

const cheeseburger = 3;
const fries = 5;
const cola = 7;
const sprite = 9;
const nuggets = 11;
const pie = 13;

const demoCatalog = {
  cheeseburger: CatalogProduct(id: cheeseburger, name: 'Cheeseburger'),
  fries: CatalogProduct(id: fries, name: 'French fries'),
  cola: CatalogProduct(id: cola, name: 'Coca-Cola', variant: '0.5 L'),
  sprite: CatalogProduct(id: sprite, name: 'Sprite', variant: '0.5 L'),
  nuggets: CatalogProduct(id: nuggets, name: 'Chicken nuggets'),
  pie: CatalogProduct(id: pie, name: 'Apple pie'),
};

OrderLine _line(int lineId, int productId) => OrderLine(
  lineId: lineId,
  productId: productId,
  name: demoCatalog[productId]!.name,
  variant: demoCatalog[productId]!.variant,
  expected: 1,
);

/// Receipt #1042: one each of five catalog products.
EngineSnapshot order1042() => EngineSnapshot(
  orderNumber: '1042',
  lines: [
    _line(1, cheeseburger),
    _line(2, fries),
    _line(3, nuggets),
    _line(4, pie),
    _line(5, cola),
  ],
);

/// Receipt #1044: Coca-Cola replaced by Fanta Orange 0.5 L, absent from the
/// catalog.
EngineSnapshot order1044() => EngineSnapshot(
  orderNumber: '1044',
  lines: [
    _line(1, cheeseburger),
    _line(2, fries),
    _line(3, nuggets),
    _line(4, pie),
    const OrderLine(
      lineId: 5,
      productId: null,
      name: 'Fanta Orange',
      variant: '0.5 L',
      expected: 1,
    ),
  ],
);

final t0 = DateTime.utc(2026, 12, 19, 12);

/// Feeds scripted observations at two analyzed frames per second and keeps
/// every effect for assertions.
class Run {
  Run(EngineSnapshot order, {PackingRules rules = const PackingRules()})
    : engine = PackingEngine(
        snapshot: order,
        catalog: demoCatalog,
        startedAt: t0,
        rules: rules,
      );

  final PackingEngine engine;
  final effects = <PackingEffect>[];
  int seq = 0;
  DateTime now = t0;

  static const step = Duration(milliseconds: 500);

  List<PackingEffect> frame({
    List<int> hands = const [],
    bool unknown = false,
    bool overBag = false,
    bool bagVisible = true,
    bool blocked = false,
  }) {
    seq++;
    now = now.add(step);
    final out = engine.observe(
      FrameObservation(
        seq: seq,
        capturedAt: now,
        itemsInHands: hands,
        unknownItemInHands: unknown,
        handOverBag: overBag,
        bagVisible: bagVisible,
        viewBlocked: blocked,
      ),
    );
    effects.addAll(out);
    return out;
  }

  void frames(int n, {List<int> hands = const [], bool overBag = false}) {
    for (var i = 0; i < n; i++) {
      frame(hands: hands, overBag: overBag);
    }
  }

  List<PackingEffect> failed() {
    seq++;
    now = now.add(step);
    final out = engine.frameFailed(seq, now);
    effects.addAll(out);
    return out;
  }

  /// Pick up, bring over the bag, let go: the normal way to pack one item.
  void pack(int productId) {
    frames(2, hands: [productId]);
    frame(hands: [productId], overBag: true);
    frames(2);
  }

  /// Wait without frames (timers only).
  List<PackingEffect> wait(Duration d) {
    now = now.add(d);
    final out = engine.tick(now);
    effects.addAll(out);
    return out;
  }

  int packed(int lineId) =>
      engine.lines.firstWhere((l) => l.lineId == lineId).packed;

  List<T> of<T extends PackingEffect>() => effects.whereType<T>().toList();

  List<Discrepancy> open([DiscrepancyKind? kind]) => [
    for (final d in engine.openDiscrepancies)
      if (kind == null || d.kind == kind) d,
  ];
}
