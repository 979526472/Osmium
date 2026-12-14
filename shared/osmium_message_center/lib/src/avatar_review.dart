import 'dart:async';

import 'package:flutter/widgets.dart';

class AvatarReview {
  const AvatarReview._(this.id, this.state, this.startedAt);
  static const none = AvatarReview._('', '', 0);

  final String id;
  final String state;
  final int startedAt;

  bool get pending => state == 'pending';

  static AvatarReview parse(Object? raw) {
    if (raw is! Map) return none;
    final id = raw['id'];
    final state = raw['state'];
    final submitted = raw['submitted'];
    if (id is! String || state is! String || submitted is! int) return none;
    final serverNow = raw['server_time'];
    final offset = serverNow is int
        ? DateTime.now().millisecondsSinceEpoch - serverNow
        : 0;
    return AvatarReview._(id, state, submitted + offset);
  }

  Map<String, Object> toJson() => {
    'id': id,
    'state': state,
    'submitted': startedAt,
  };
}

class AvatarReviewMonitor {
  AvatarReviewMonitor({required this.refresh, required this.report});

  final Future<void> Function() refresh;
  final ValueChanged<String> report;
  Timer? _poll;
  Timer? _debounce;
  AvatarReview _review = AvatarReview.none;
  bool _busy = false;
  bool _disposed = false;
  bool _queued = false;

  void update(AvatarReview review) {
    if (_disposed) return;
    final previous = _review;
    _review = review;
    if (review.pending) {
      _poll ??= Timer.periodic(const Duration(seconds: 15), (_) => request());
    } else {
      _poll?.cancel();
      _poll = null;
      if (previous.pending && review.id == previous.id) report(review.state);
    }
  }

  void request() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _refresh);
  }

  Future<void> _refresh() async {
    if (_disposed) return;
    if (_busy) {
      _queued = true;
      return;
    }
    _busy = true;
    try {
      await refresh();
    } finally {
      _busy = false;
      if (_queued) {
        _queued = false;
        request();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _debounce?.cancel();
  }
}

class AvatarReviewOverlay extends StatefulWidget {
  const AvatarReviewOverlay({
    required this.review,
    required this.label,
    required this.child,
    super.key,
  });

  final AvatarReview review;
  final String label;
  final Widget child;

  @override
  State<AvatarReviewOverlay> createState() => _AvatarReviewOverlayState();
}

class _AvatarReviewOverlayState extends State<AvatarReviewOverlay> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(AvatarReviewOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.review.pending != widget.review.pending) _sync();
  }

  void _sync() {
    _timer?.cancel();
    if (widget.review.pending) {
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.review.pending) return widget.child;
    final elapsed =
        ((DateTime.now().millisecondsSinceEpoch - widget.review.startedAt) ~/
                1000)
            .clamp(0, 359999);
    final clock =
        '${(elapsed ~/ 60).toString().padLeft(2, '0')}:${(elapsed % 60).toString().padLeft(2, '0')}';
    return Semantics(
      label: '${widget.label} $clock',
      child: Stack(
        alignment: Alignment.center,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipOval(
                child: ColoredBox(
                  color: const Color(0xA8000000),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.label,
                            style: const TextStyle(
                              color: Color(0xFFEEEEEE),
                              fontSize: 11,
                            ),
                          ),
                          Text(
                            clock,
                            style: const TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
