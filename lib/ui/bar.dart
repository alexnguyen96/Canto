part of 'widgets.dart';

/// A thin line to drag along: for places in books, places in audio, volume.
/// All of it is one ink.
class Bar extends StatefulWidget {
  const Bar({
    super.key,
    required this.value,
    required this.ink,
    this.onChanged,
    this.onEnd,
    this.label,
    this.thickness = 3,
    this.knob = 6,
    this.shades = const [],
  });

  /// From 0 to 1.
  final double value;
  final Color ink;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onEnd;
  final String? label;
  final double thickness;
  final double knob;

  /// Stretches to show as different: ads.
  final List<(double, double)> shades;

  @override
  State<Bar> createState() => _BarState();
}

class _BarState extends State<Bar> {
  bool _held = false;
  double _at = 0;

  void _move(double dx, double width) {
    _at = ((dx - widget.knob) / math.max(1, width - widget.knob * 2)).clamp(
      0,
      1,
    );
    widget.onChanged?.call(_at);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      void end() {
        if (!_held) return;
        setState(() => _held = false);
        widget.onEnd?.call(_at);
      }

      void step(double by) {
        final v = (widget.value + by).clamp(0.0, 1.0);
        widget.onChanged?.call(v);
        widget.onEnd?.call(v);
      }

      return Semantics(
        slider: true,
        label: widget.label,
        value: '${(widget.value * 100).round()}%',
        increasedValue: '${((widget.value + .02).clamp(0, 1) * 100).round()}%',
        decreasedValue: '${((widget.value - .02).clamp(0, 1) * 100).round()}%',
        onIncrease: () => step(.02),
        onDecrease: () => step(-.02),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            _move(d.localPosition.dx, w);
            widget.onEnd?.call(_at);
          },
          onHorizontalDragStart: (d) {
            setState(() => _held = true);
            _move(d.localPosition.dx, w);
          },
          onHorizontalDragUpdate: (d) => _move(d.localPosition.dx, w),
          onHorizontalDragEnd: (_) => end(),
          onHorizontalDragCancel: end,
          child: SizedBox(
            height: 32,
            width: double.infinity,
            child: CustomPaint(
              painter: _BarPainter(
                widget.value.clamp(0, 1),
                widget.ink,
                widget.thickness,
                _held ? widget.knob * 1.7 : widget.knob,
                widget.knob,
                widget.shades,
                context.isEink,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _BarPainter extends CustomPainter {
  const _BarPainter(
    this.value,
    this.ink,
    this.thickness,
    this.knob,
    this.inset,
    this.shades,
    this.eink,
  );
  final double value;
  final Color ink;
  final double thickness;
  final double knob;
  final double inset;
  final List<(double, double)> shades;

  /// Draws what is left as a hairline: such screens lose light greys.
  final bool eink;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2, w = size.width - inset * 2;
    RRect line(double from, double to, [double? thick]) {
      final h = (thick ?? thickness) / 2;
      return RRect.fromLTRBR(
        inset + w * from,
        y - h,
        inset + w * to,
        y + h,
        Radius.circular(h),
      );
    }

    final p = Paint();
    canvas.drawRRect(
      line(0, 1, eink ? 1 : null),
      p..color = eink ? ink : ink.withValues(alpha: ink.a * .2),
    );
    for (final (a, b) in shades) {
      canvas.drawRRect(
        line(a.clamp(0, 1), b.clamp(0, 1)),
        p..color = ink.withValues(alpha: ink.a * (eink ? .5 : .3)),
      );
    }
    p.color = ink;
    if (value > 0) canvas.drawRRect(line(0, value), p);
    if (knob > 0) canvas.drawCircle(Offset(inset + w * value, y), knob, p);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.value != value ||
      old.ink != ink ||
      old.knob != knob ||
      old.shades.length != shades.length;
}
