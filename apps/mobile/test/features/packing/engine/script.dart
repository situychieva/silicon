import '../../../support/bag_scene.dart';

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

/// Ten observations per second with small camera translations.
class Run {
  Run(EngineSnapshot order)
    : engine = PackingEngine(
        snapshot: order,
        catalog: demoCatalog,
        startedAt: t0,
      );

  final PackingEngine engine;
  final effects = <PackingEffect>[];
  int seq = 0;
  DateTime now = t0;

  void frame(Pose pose, {ProductIdentity? item, DateTime? capturedAt}) {
    now = now.add(const Duration(milliseconds: 100));
    seq++;
    effects.addAll(
      engine.observe(
        scene(now, pose, dx: seq % 4, dy: -(seq % 5)),
        match: item == null
            ? null
            : (at: capturedAt ?? now, region: packageRegion, item: item),
      ),
    );
  }

  void play(List<Pose> poses) {
    for (final pose in poses) {
      frame(pose);
    }
  }

  void hold([int? productId]) {
    frame(Pose.held);
    if (productId != null) {
      identify((
        productId: productId,
        lineId: engine.lineForProduct(productId)?.lineId,
        label: demoCatalog[productId]!.label,
      ));
    }
  }

  void identify(ProductIdentity item, {DateTime? at}) {
    frame(Pose.held, item: item, capturedAt: at);
    frame(Pose.gripped);
  }

  void pack(int productId) {
    hold(productId);
    play(entry);
  }

  void idle(int count, {Pose pose = Pose.empty}) {
    for (var i = 0; i < count; i++) {
      frame(pose);
    }
  }

  int packed(int lineId) =>
      engine.lines.firstWhere((l) => l.lineId == lineId).packed;

  List<T> of<T extends PackingEffect>() => effects.whereType<T>().toList();

  List<Discrepancy> open([DiscrepancyKind? kind]) => [
    for (final d in engine.openDiscrepancies)
      if (kind == null || d.kind == kind) d,
  ];
}
