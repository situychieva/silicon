import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Locks the device orientation while [child] is on screen.
///
/// Merchant screens use [OrientationLock.portrait]. Packing screens (phone
/// worn on the chest mount) use [OrientationLock.landscape].
///
/// The lock is applied in `initState`. Switch between merchant and packing
/// mode with `context.go(...)`, which replaces the page, rather than
/// `context.push(...)`, which would leave the old lock stale after a pop.
class OrientationLock extends StatefulWidget {
  const OrientationLock({
    super.key,
    required this.orientations,
    required this.child,
  });

  const OrientationLock.portrait({super.key, required this.child})
    : orientations = const [DeviceOrientation.portraitUp];

  const OrientationLock.landscape({super.key, required this.child})
    : orientations = const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ];

  final List<DeviceOrientation> orientations;
  final Widget child;

  @override
  State<OrientationLock> createState() => _OrientationLockState();
}

class _OrientationLockState extends State<OrientationLock> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(widget.orientations);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
