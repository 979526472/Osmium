part of 'home_shell.dart';

enum _NavIconKind { devices, lan, launch, assist, me }

class _RoundedNavIcon extends StatefulWidget {
  const _RoundedNavIcon({
    super.key,
    required this.kind,
    required this.selected,
    required this.selectedColor,
    required this.unselectedColor,
  });

  final _NavIconKind kind;
  final bool selected;
  final Color selectedColor;
  final Color unselectedColor;

  @override
  State<_RoundedNavIcon> createState() => _RoundedNavIconState();
}

class _RoundedNavIconState extends State<_RoundedNavIcon>
    with SingleTickerProviderStateMixin {
  late final _selection = AnimationController(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _selection.duration = OsmiumMotion.durationOr(context, OsmiumMotion.small);
    if (_selection.duration == Duration.zero) {
      _selection.value = widget.selected ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(_RoundedNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    if (widget.selected) {
      _selection.forward();
    } else {
      _selection.reverse();
    }
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(22),
      painter: _RoundedNavIconPainter(
        kind: widget.kind,
        selection: _selection,
        selectedColor: widget.selectedColor,
        unselectedColor: widget.unselectedColor,
      ),
    ),
  );
}

class _RoundedNavIconPainter extends CustomPainter {
  const _RoundedNavIconPainter({
    required this.kind,
    required this.selection,
    required this.selectedColor,
    required this.unselectedColor,
  }) : super(repaint: selection);

  final _NavIconKind kind;
  final Animation<double> selection;
  final Color selectedColor;
  final Color unselectedColor;

  static const _lineWidth = 1.6;
  static const _phone = RRect.fromLTRBXY(13.9, 8.1, 22.6, 21.2, 3.1, 3.1);
  static final _monitorClip = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(const Rect.fromLTWH(0, 0, 24, 24))
    ..addRRect(_phone.inflate(1.1));

  static final _lanBranch = Path()
    ..moveTo(11.2, 9.2)
    ..lineTo(12.8, 9.2)
    ..lineTo(12.8, 10.5)
    ..quadraticBezierTo(12.8, 11.2, 13.5, 11.2)
    ..lineTo(15.6, 11.2)
    ..cubicTo(17.6, 11.2, 18.8, 12.4, 18.8, 14.4)
    ..lineTo(18.8, 14.8)
    ..lineTo(17.2, 14.8)
    ..lineTo(17.2, 14.4)
    ..quadraticBezierTo(17.2, 12.8, 15.6, 12.8)
    ..lineTo(8.4, 12.8)
    ..quadraticBezierTo(6.8, 12.8, 6.8, 14.4)
    ..lineTo(6.8, 14.8)
    ..lineTo(5.2, 14.8)
    ..lineTo(5.2, 14.4)
    ..cubicTo(5.2, 12.4, 6.4, 11.2, 8.4, 11.2)
    ..lineTo(10.5, 11.2)
    ..quadraticBezierTo(11.2, 11.2, 11.2, 10.5)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final progress = Curves.easeInOut.transform(selection.value);
    final openness = math.sqrt(1 - progress);
    final ink = Paint()
      ..color = Color.lerp(unselectedColor, selectedColor, progress)!;
    final shape = Path()..fillType = PathFillType.evenOdd;

    void addNode(RRect outer, {RRect? window}) {
      shape.addRRect(outer);
      if (openness == 0 && window == null) return;
      final closed =
          window ??
          RRect.fromRectXY(
            Rect.fromCircle(center: outer.center, radius: 0),
            0,
            0,
          );
      shape.addRRect(RRect.lerp(closed, outer.deflate(_lineWidth), openness)!);
    }

    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 24);
    switch (kind) {
      case _NavIconKind.devices:
        addNode(const RRect.fromLTRBXY(1.4, 2.8, 18.2, 16, 4.5, 4.5));
        canvas.save();
        canvas.clipPath(_monitorClip);
        canvas.drawPath(shape, ink);
        canvas.restore();
        shape.reset();
        shape.fillType = PathFillType.evenOdd;
        shape.addRRect(const RRect.fromLTRBXY(5.5, 18.2, 12.3, 20, 0.9, 0.9));
        addNode(
          _phone,
          window: const RRect.fromLTRBXY(16.4, 11.2, 20.1, 18.1, 1.2, 1.2),
        );
      case _NavIconKind.lan:
        shape.addPath(_lanBranch, Offset.zero);
        addNode(const RRect.fromLTRBXY(7.2, 1.8, 16.8, 9.2, 3, 3));
        addNode(const RRect.fromLTRBXY(1.6, 14.8, 10.4, 22.2, 2.9, 2.9));
        addNode(const RRect.fromLTRBXY(13.6, 14.8, 22.4, 22.2, 2.9, 2.9));
      case _NavIconKind.launch:
        const tile = RRect.fromLTRBXY(2.2, 2.2, 11.2, 11.2, 4.1, 4.1);
        addNode(tile);
        addNode(const RRect.fromLTRBXY(12.8, 2.2, 21.8, 11.2, 4.5, 4.5));
        addNode(tile.shift(const Offset(0, 10.6)));
        addNode(tile.shift(const Offset(10.6, 10.6)));
      case _NavIconKind.assist:
        const arc = Rect.fromLTRB(3.4, 3.4, 20.6, 20.6);
        final link = Paint()
          ..color = ink.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = _lineWidth
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(arc, math.pi * 1.06, math.pi * 0.42, false, link);
        canvas.drawArc(arc, math.pi * 0.06, math.pi * 0.42, false, link);
        addNode(const RRect.fromLTRBXY(12.6, 2.5, 21.5, 11.4, 3.8, 3.8));
        addNode(const RRect.fromLTRBXY(2.5, 12.6, 11.4, 21.5, 3.8, 3.8));
      case _NavIconKind.me:
        addNode(const RRect.fromLTRBXY(7.3, 2.3, 16.7, 11.7, 4.7, 4.7));
        addNode(
          RRect.fromRectAndCorners(
            const Rect.fromLTRB(4.3, 12.8, 19.7, 21.6),
            topLeft: const Radius.elliptical(7.7, 6.4),
            topRight: const Radius.elliptical(7.7, 6.4),
            bottomLeft: const Radius.circular(2.4),
            bottomRight: const Radius.circular(2.4),
          ),
        );
    }
    canvas.drawPath(shape, ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RoundedNavIconPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.selection != selection ||
      oldDelegate.selectedColor != selectedColor ||
      oldDelegate.unselectedColor != unselectedColor;
}
