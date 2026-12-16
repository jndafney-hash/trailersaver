import 'package:material_ui/material_ui.dart';

/// A bold outline around whatever is selected when using a controller or
/// keyboard, so it's easy to see from the couch. Hidden for mouse use.
///
/// Only does work when something changes (focus moves, a scroll, the window
/// resizes), never every frame, so it costs nothing while idle.
class FocusRing extends StatefulWidget {
  /// Ticks when the page scrolls, so the outline can follow.
  final Listenable scrolled;
  const FocusRing({super.key, required this.scrolled});

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> with WidgetsBindingObserver {
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_soon);
    FocusManager.instance.addHighlightModeListener(_onMode);
    widget.scrolled.addListener(_soon);
    WidgetsBinding.instance.addObserver(this);
    _soon();
  }

  @override
  void didChangeMetrics() => _soon();

  void _onMode(FocusHighlightMode _) => _soon();

  /// Measure after the current frame is laid out.
  void _soon() => WidgetsBinding.instance.addPostFrameCallback((_) => _check());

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
    FocusManager.instance.removeListener(_soon);
    FocusManager.instance.removeHighlightModeListener(_onMode);
    widget.scrolled.removeListener(_soon);
    WidgetsBinding.instance.removeObserver(this);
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
