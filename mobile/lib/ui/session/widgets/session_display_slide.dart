import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';

class SessionDisplaySlide extends StatefulWidget {
  const SessionDisplaySlide({
    super.key,
    required this.controller,
    required this.viewport,
    required this.video,
    required this.overlays,
    required this.onPrepare,
  });

  final RemoteSessionController controller;
  final Size viewport;
  final Widget video;
  final List<Widget> overlays;
  final VoidCallback onPrepare;

  @override
  State<SessionDisplaySlide> createState() => _SessionDisplaySlideState();
}

class _SessionDisplaySlideState extends State<SessionDisplaySlide>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _canvas = GlobalKey();
  late final AnimationController _slide =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 340),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });
  ui.Image? _outgoing;
  int? _source;
  Offset _direction = Offset.zero;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.displaySwitch.addListener(_onSwitch);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced =
        OsmiumMotion.reduced(context) || !TickerMode.valuesOf(context).enabled;
    if (_reduced) _release();
  }

  @override
  void didUpdateWidget(SessionDisplaySlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.displaySwitch.removeListener(_onSwitch);
      widget.controller.displaySwitch.addListener(_onSwitch);
      _release();
    } else if (oldWidget.viewport != widget.viewport) {
      _release();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _finish();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.displaySwitch.removeListener(_onSwitch);
    _outgoing?.dispose();
    _slide.dispose();
    super.dispose();
  }

  void _release() {
    if (_outgoing == null) return;
    _slide.stop();
    _outgoing!.dispose();
    _outgoing = null;
    _source = null;
  }

  void _finish() {
    if (mounted && _outgoing != null) setState(_release);
  }

  Offset _entrySide(List<HostDisplayDto> displays, int source, int target) {
    final from = displays.where((d) => d.index == source).firstOrNull;
    final to = displays.where((d) => d.index == target).firstOrNull;
    if (from != null &&
        to != null &&
        from.left != null &&
        from.top != null &&
        to.left != null &&
        to.top != null) {
      final dx = to.left! - from.left! + (to.width - from.width) / 2;
      final dy = to.top! - from.top! + (to.height - from.height) / 2;
      if (dy.abs() > dx.abs()) return Offset(0, dy.sign);
      if (dx != 0) return Offset(dx.sign, 0);
    }
    return Offset(target > source ? 1 : -1, 0);
  }

  ui.Image? _capture() {
    final boundary = _canvas.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      return null;
    }
    final size = boundary.size;
    final ratio = math.min(
      View.of(context).devicePixelRatio,
      math.min(
        2560 / size.longestSide,
        math.sqrt(2400000 / size.width / size.height),
      ),
    );
    try {
      return boundary.toImageSync(pixelRatio: ratio);
    } catch (_) {
      return null;
    }
  }

  void _onSwitch() {
    final controller = widget.controller;
    final change = controller.displaySwitch.value;
    final host = controller.hostStatus;
    if (change == null ||
        _reduced ||
        controller.textureId == null ||
        host.requiresSecureDesktopInput ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _finish();
      return;
    }
    if (change.ready) {
      if (_source == change.target) {
        _finish();
      } else if (_outgoing != null) {
        _slide.forward(from: 0);
      }
      return;
    }
    if (_outgoing == null || _slide.isAnimating) {
      final image = _capture();
      if (image == null) {
        _finish();
        return;
      }
      _release();
      _source = host.activeDisplayIndex;
      _outgoing = image;
      _slide.reset();
      widget.onPrepare();
    }
    setState(() {
      _direction =
          change.entrySide ??
          _entrySide(host.displays, _source!, change.target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = _outgoing == null
        ? null
        : RawImage(image: _outgoing, fit: BoxFit.fill);
    final distance = _direction.scale(
      widget.viewport.width,
      widget.viewport.height,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: _canvas,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _slide,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.black),
                    widget.video,
                  ],
                ),
              ),
              builder: (context, video) {
                final progress = Curves.easeInOutCubic.transform(_slide.value);
                final delta = distance * progress;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Transform.translate(
                      offset: outgoing == null || progress == 0
                          ? Offset.zero
                          : distance - delta,
                      child: video,
                    ),
                    if (outgoing != null)
                      Transform.translate(offset: -delta, child: outgoing),
                  ],
                );
              },
            ),
          ),
        ),
        ...widget.overlays,
        if (outgoing != null) const AbsorbPointer(child: SizedBox.expand()),
      ],
    );
  }
}
