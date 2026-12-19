import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Locks the device orientation while [child] is on screen.
///
/// Merchant screens use [OrientationLock.portrait]. Packing screens use
/// [OrientationLock.packing]: the phone may sit on a chest mount in
/// landscape or be held or stood up in portrait.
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

  /// Portrait and both landscape sides. Upside-down portrait stays off, as
  /// on iPhone generally.
  const OrientationLock.packing({super.key, required this.child})
    : orientations = const [
        DeviceOrientation.portraitUp,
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
