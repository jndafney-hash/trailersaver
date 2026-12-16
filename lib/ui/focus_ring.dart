import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// A bold outline around whatever is selected when using a controller or
/// keyboard, so it's easy to see from the couch. Hidden for mouse use.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key});

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_check);
    FocusManager.instance.addHighlightModeListener(_onMode);
    // Runs every frame, so the ring follows scrolling.
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (mounted) SchedulerBinding.instance.addPostFrameCallback((_) => _check());
    });
  }

  void _onMode(FocusHighlightMode _) => _check();

  void _check() {
    if (!mounted) return;
    final focus = FocusManager.instance.primaryFocus;
    Rect? rect;
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional &&
        focus != null &&
        focus is! FocusScopeNode &&
        focus.context != null &&
        focus.context!.findRenderObject()?.attached == true) {
      rect = focus.rect;
      // Huge areas (a whole page that took focus) aren't worth outlining.
      final screen = MediaQuery.sizeOf(context);
      if (rect.width > screen.width * 0.9 && rect.height > screen.height * 0.9) rect = null;
    }
    if (rect != _rect) setState(() => _rect = rect);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_check);
    FocusManager.instance.removeHighlightModeListener(_onMode);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rect = _rect;
    if (rect == null) return const SizedBox.shrink();
    return Positioned.fromRect(
      rect: rect.inflate(4),
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Theme.of(context).colorScheme.primary, width: 3),
          ),
        ),
      ),
    );
  }
}
