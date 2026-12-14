import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/ui/session/remote_session_page.dart';

void main() {
  test(
    'Dock guard preserves remote bottom edge and precise movement above it',
    () {
      expect(remotePointerY(1076, 1080, 1080), 1);
      expect(remotePointerY(1079, 1080, 1080), 1);
      expect(remotePointerY(1048, 1080, 1080), 1048 / 1080);
      expect(remotePointerY(540, 1080, 1080), 0.5);
      var last = 0.0;
      for (var y = 1048.0; y <= 1076; y += 0.5) {
        final mapped = remotePointerY(y, 1080, 1080);
        expect(mapped, greaterThan(last));
        last = mapped;
      }
    },
  );

  test(
    'windowed and letterboxed sessions retain normal pointer coordinates',
    () {
      expect(remotePointerY(1076, 1080, null), 1076 / 1080);
      expect(remotePointerY(1076, 1080, 1200), 1076 / 1080);
      expect(remotePointerY(1076, 1080, 1088), 1076 / 1080);
      // Two points of letterboxing cover only half the local guard.
      expect(remotePointerY(1078, 1080, 1084), 1);
      expect(remotePointerY(1077, 1080, 1084), lessThan(1));
    },
  );

  testWidgets(
    'fullscreen edges reach the game; dragging the control stays local',
    (tester) async {
      final position = ValueNotifier(const Alignment(1, -0.55));
      addTearDown(position.dispose);
      final hover = <Offset>[];
      var gameClicks = 0;
      var menuClicks = 0;
      const key = ValueKey('control');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerHover: (event) => hover.add(event.position),
                onPointerDown: (_) => gameClicks++,
              ),
              FloatingSessionControl(
                position: position,
                child: GestureDetector(
                  key: key,
                  behavior: HitTestBehavior.opaque,
                  onTap: () => menuClicks++,
                ),
              ),
            ],
          ),
        ),
      );
      final button = find.byKey(key);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 300));
      await mouse.moveTo(tester.getCenter(button));
      await mouse.down(tester.getCenter(button));
      await mouse.moveTo(const Offset(0, 0));
      await mouse.up();
      await tester.pump();
      expect(tester.getTopLeft(button), const Offset(16, 16));
      expect(gameClicks, 0);
      expect(menuClicks, 0);
      const edges = [
        Offset(20, 1),
        Offset(400, 1),
        Offset(799, 1),
        Offset(799, 300),
        Offset(400, 599),
        Offset(1, 300),
      ];
      for (final point in edges) {
        await mouse.moveTo(point);
        await tester.pump();
        expect(hover.last, point);
      }
      await mouse.removePointer();
      await tester.tap(button);
      expect(menuClicks, 1);
      expect(gameClicks, 0);
      await tester.tapAt(edges.first);
      expect(gameClicks, 1);
      position.value = Alignment.bottomRight;
      await tester.binding.setSurfaceSize(const Size(640, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pump();
      expect(tester.getBottomRight(button), const Offset(624, 404));
    },
  );
}
