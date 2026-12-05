import 'package:dionysos/data/rating.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:flutter/material.dart';

/// Upper bound on rendered stars; the count can come from an extension's
/// custom UI and is otherwise unvalidated.
const maxDisplayedStars = 10;

class Stardisplay extends StatelessWidget {
  final IconData icon;
  final double width;
  final double height;
  final double fill;
  final Color color;
  final Color bgcolor;
  final int maxstars;
  final String? semanticLabel;

  const Stardisplay({
    super.key,
    this.icon = Icons.star,
    required this.width,
    required this.height,
    required this.fill,
    this.maxstars = 5,
    this.bgcolor = Colors.grey,
    this.color = Colors.white,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    if (this.fill.isNaN || this.fill < 0) {
      return const SizedBox.shrink();
    }
    final fill = this.fill.clamp(0.0, 1.0);
    return Semantics(
      label:
          semanticLabel ??
          'Rating ${(fill * maxstars).toStringAsFixed(1)} of $maxstars',
      child: ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (Rect rect) {
          return LinearGradient(
            stops: [0, fill, fill],
            colors: [color, color, color.withValues(alpha: 0)],
          ).createShader(rect);
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(
            maxstars,
            (index) => Icon(icon, size: width, color: bgcolor),
          ),
        ),
      ),
    );
  }
}

class StarRatingInput extends StatefulWidget {
  final double? value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double?> onChangeEnd;
  final RatingStep step;
  final int maxStars;
  final double size;
  final Color? color;

  const StarRatingInput({
    super.key,
    required this.value,
    required this.onChangeEnd,
    this.onChanged,
    this.step = RatingStep.tenth,
    this.maxStars = 5,
    this.size = 24,
    this.color,
  });

  @override
  State<StarRatingInput> createState() => _StarRatingInputState();
}

class _StarRatingInputState extends State<StarRatingInput> {
  double? _dragValue;

  double _valueAt(Offset local) => snapRating(
    local.dx / (widget.size * widget.maxStars) * maxUserRating,
    widget.step,
  );

  void _preview(double value) {
    if (value == _dragValue) return;
    setState(() => _dragValue = value);
    widget.onChanged?.call(value);
  }

  void _commit(double? value) {
    setState(() => _dragValue = null);
    widget.onChangeEnd(value);
  }

  void _nudge(int direction) {
    final current = widget.value ?? 0;
    final next = (current + direction * widget.step.size).clamp(
      0.0,
      maxUserRating,
    );
    _commit(next < widget.step.size ? null : roundRating(next));
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor = widget.color ?? DionColors.star;
    final scheme = Theme.of(context).colorScheme;
    final dimColor = Color.alphaBlend(
      scheme.onSurface.withValues(alpha: 0.25),
      scheme.surface,
    );
    final shown = _dragValue ?? widget.value;
    String describe(double? v) =>
        v == null ? 'not rated' : '${v.toStringAsFixed(1)} of $maxUserRating';
    return Semantics(
      slider: true,
      label: 'Your rating',
      value: describe(shown),
      increasedValue: describe(
        roundRating(
          ((shown ?? 0) + widget.step.size).clamp(0.0, maxUserRating),
        ),
      ),
      decreasedValue: describe(
        (shown ?? 0) - widget.step.size < widget.step.size
            ? null
            : roundRating((shown ?? 0) - widget.step.size),
      ),
      onIncrease: () => _nudge(1),
      onDecrease: () => _nudge(-1),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final value = _valueAt(details.localPosition);
            _commit(value == widget.value ? null : value);
          },
          onHorizontalDragStart: (details) =>
              _preview(_valueAt(details.localPosition)),
          onHorizontalDragUpdate: (details) =>
              _preview(_valueAt(details.localPosition)),
          onHorizontalDragEnd: (_) => _commit(_dragValue ?? widget.value),
          onHorizontalDragCancel: () => setState(() => _dragValue = null),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: DionSpacing.xs),
            child: Stardisplay(
              width: widget.size,
              height: widget.size,
              fill: (shown ?? 0) / maxUserRating,
              maxstars: widget.maxStars,
              color: effectiveColor,
              bgcolor: dimColor,
            ),
          ),
        ),
      ),
    );
  }
}
