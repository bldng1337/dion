import 'package:dionysos/data/settings/binding.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class BindingAction {
  final Setting<List<InputBinding>, dynamic> setting;
  final VoidCallback onTrigger;

  const BindingAction({required this.setting, required this.onTrigger});
}

class BindingDispatcher extends StatefulWidget {
  final List<BindingAction> actions;
  final Widget child;

  /// Whether mouse pointers can trigger swipe bindings.
  ///
  /// Must be disabled when the child contains a SelectionArea: mouse-drag
  /// text selection goes through the gesture arena, and the swipe
  /// recognizers here have a smaller slop than the selection pan
  /// recognizer, so they would always win and selection would never start.
  final bool mouseDrags;

  /// Whether swipe bindings are active. Off while the child needs every drag
  /// itself, e.g. to pan a zoomed image.
  final bool swipes;

  const BindingDispatcher({
    super.key,
    required this.actions,
    required this.child,
    this.mouseDrags = true,
    this.swipes = true,
  });

  @override
  State<BindingDispatcher> createState() => _BindingDispatcherState();
}

class _BindingDispatcherState extends State<BindingDispatcher>
    with StateDisposeScopeMixin {
  final GlobalKey _gestureKey = GlobalKey();

  static const double _swipeMinDistance = 64;

  // Drag recognizers ignore mouse pointers by default; swipes were
  // previously raw Listener events, so keep mouse working (unless
  // [BindingDispatcher.mouseDrags] opts out for selectable text).
  static const Set<PointerDeviceKind> _dragDevices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };

  Offset? _downLocal;
  Offset? _tapDownLocal;
  Offset? _dragStartLocal;
  Offset? _dragLocal;
  Size? _size;

  @override
  void initState() {
    super.initState();
    KeyObserver(_handleKey).disposedBy(scope);
  }

  bool _isTypingContext() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorStateOfType<EditableTextState>() != null;
  }

  BindingAction? _actionFor(KeyEvent event) => widget.actions
      .where(
        (action) => action.setting.value.whereType<KeyBind>().any(
          (binding) => binding.matchesKey(event.logicalKey),
        ),
      )
      .firstOrNull;

  KeyEventResult _absorbBoundKey(FocusNode node, KeyEvent event) =>
      event is! KeyUpEvent && !_isTypingContext() && _actionFor(event) != null
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    // Only act while this dispatcher's route is the topmost one; shortcuts
    // must not fire while a dialog or a pushed settings page overlays the
    // player, and must not hijack keys while the user is typing.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (_isTypingContext()) return false;
    final action = _actionFor(event);
    action?.onTrigger();
    return action != null;
  }

  InputZone _zoneOf(Offset? local) {
    if (local == null) return InputZone.full;
    final box = _gestureKey.currentContext?.findRenderObject() as RenderBox?;
    final size = box?.hasSize ?? false ? box!.size : (_size ?? Size.zero);
    return InputZone.fromPosition(local, size);
  }

  void _triggerGesture(InputBinding candidate) {
    for (final action in widget.actions) {
      for (final binding in action.setting.value) {
        if (_gestureEquals(binding, candidate)) {
          action.onTrigger();
          return;
        }
      }
    }
  }

  bool _gestureEquals(InputBinding a, InputBinding b) {
    if (a is SwipeGesture && b is SwipeGesture) {
      return a.direction == b.direction && a.zone.matches(b.zone);
    }
    if (a is TapGesture && b is TapGesture) {
      return a.count == b.count && a.zone.matches(b.zone);
    }
    if (a is LongPressGesture && b is LongPressGesture) {
      return a.zone.matches(b.zone);
    }
    return false;
  }

  bool get _hasDoubleTap => widget.actions.any(
    (action) => action.setting.value.whereType<TapGesture>().any(
      (binding) => binding.count == 2,
    ),
  );

  void _onDragStart(DragStartDetails details) {
    final box = _gestureKey.currentContext?.findRenderObject() as RenderBox?;
    _size = box?.size ?? Size.zero;
    _dragStartLocal = details.localPosition;
    _dragLocal = details.localPosition;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _dragLocal = details.localPosition;
  }

  void _onDragEnd(DragEndDetails details) {
    final start = _dragStartLocal;
    final current = _dragLocal;
    _dragStartLocal = null;
    _dragLocal = null;
    if (start == null || current == null) return;
    final delta = current - start;
    if (delta.distance >= _swipeMinDistance) {
      _triggerGesture(
        SwipeGesture(_classifySwipe(delta), zone: _zoneOf(start)),
      );
    }
  }

  void _onDragCancel() {
    _dragStartLocal = null;
    _dragLocal = null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(widget.actions.map((a) => a.setting)),
      builder: (context, _) {
        // Swipes are detected with arena-based drag recognizers instead of
        // raw Listener events so that a scrollable which consumes the drag
        // (inner recognizers win the arena) does not also trigger a page
        // jump - touching a scroll list used to scroll *and* swipe.
        final dragDevices = {
          if (widget.swipes)
            for (final device in _dragDevices)
              if (widget.mouseDrags || device != PointerDeviceKind.mouse)
                device,
        };
        final gestures = RawGestureDetector(
          key: _gestureKey,
          behavior: HitTestBehavior.translucent,
          gestures: {
            VerticalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  VerticalDragGestureRecognizer
                >(
                  () => VerticalDragGestureRecognizer(
                    supportedDevices: dragDevices,
                  ),
                  (instance) {
                    // supportedDevices is re-applied here on every build so
                    // a mouseDrags flip takes effect without recreating the
                    // recognizer.
                    instance
                      ..supportedDevices = dragDevices
                      ..onStart = _onDragStart
                      ..onUpdate = _onDragUpdate
                      ..onEnd = _onDragEnd
                      ..onCancel = _onDragCancel;
                  },
                ),
            HorizontalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  HorizontalDragGestureRecognizer
                >(
                  () => HorizontalDragGestureRecognizer(
                    supportedDevices: dragDevices,
                  ),
                  (instance) {
                    instance
                      ..supportedDevices = dragDevices
                      ..onStart = _onDragStart
                      ..onUpdate = _onDragUpdate
                      ..onEnd = _onDragEnd
                      ..onCancel = _onDragCancel;
                  },
                ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapDown: (d) => _tapDownLocal = d.localPosition,
            onTap: () {
              _triggerGesture(TapGesture(1, zone: _zoneOf(_tapDownLocal)));
              _tapDownLocal = null;
            },
            onDoubleTapDown: _hasDoubleTap
                ? (d) => _downLocal = d.localPosition
                : null,
            onDoubleTap: _hasDoubleTap
                ? () =>
                      _triggerGesture(TapGesture(2, zone: _zoneOf(_downLocal)))
                : null,
            onLongPressStart: (d) => _downLocal = d.localPosition,
            onLongPress: () =>
                _triggerGesture(LongPressGesture(zone: _zoneOf(_downLocal))),
            child: widget.child,
          ),
        );
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: _absorbBoundKey,
          child: gestures,
        );
      },
    );
  }
}

SwipeDirection _classifySwipe(Offset delta) {
  if (delta.dx.abs() >= delta.dy.abs()) {
    return delta.dx >= 0 ? SwipeDirection.right : SwipeDirection.left;
  }
  return delta.dy >= 0 ? SwipeDirection.down : SwipeDirection.up;
}
