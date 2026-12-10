import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/ui/floating_attention.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final bell = find.byType(FloatingActionButton);

  Widget host({
    int count = 1,
    VoidCallback? onOpen,
    bool reduceMotion = false,
    double? rosterWidth,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: FloatingAttention(
        count: count,
        topInset: 52,
        rosterWidth: rosterWidth,
        onOpen: onOpen ?? () {},
        child: const ColoredBox(color: Colors.white),
      ),
    ),
  );

  testWidgets('the bell only suggests arrow keys on desktop', (tester) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final s = Strings.of(tester.element(bell));
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      final expected = platform == TargetPlatform.macOS
          ? s.attentionMoveKeyboardHint
          : s.attentionMoveHint;
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: bell, matching: find.byType(Tooltip)).first,
      );
      expect(tooltip.message, endsWith(expected));
      final semantics = tester.widget<Semantics>(
        find.ancestor(of: bell, matching: find.byType(Semantics)).first,
      );
      expect(semantics.properties.hint, expected);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a touch hold moves the bell and reloads its chosen position', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opened = 0;
    Widget screen({int count = 1}) =>
        host(count: count, onOpen: () => opened++);

    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    final initial = tester.getCenter(bell);
    expect(initial, const Offset(358, 558));

    final gesture = await tester.startGesture(initial);
    await tester.pump(kLongPressTimeout);
    await gesture.moveBy(const Offset(-210, -160));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final moved = tester.getCenter(bell);
    expect(moved, initial - const Offset(210, 160));
    expect(opened, 0);

    await tester.pumpWidget(screen(count: 0));
    expect(bell, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(tester.getCenter(bell), moved);

    tester.view.physicalSize = const Size(280, 400);
    await tester.pumpAndSettle();
    final resized = tester.getRect(bell);
    expect(resized.left, greaterThanOrEqualTo(16));
    expect(resized.right, lessThanOrEqualTo(264));
    expect(resized.top, greaterThanOrEqualTo(68));
    expect(resized.bottom, lessThanOrEqualTo(384));

    await tester.tap(bell);
    expect(opened, 1);
  });

  testWidgets(
    'mouse dragging clamps within the workspace and arrows can move it',
    (tester) async {
      await tester.pumpWidget(host(rosterWidth: 340));
      await tester.pumpAndSettle();
      final initial = tester.getCenter(bell);
      expect(initial.dx, 298);
      final mouse = await tester.startGesture(
        initial,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(kLongPressTimeout);
      await mouse.moveBy(const Offset(1000, -1000));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(tester.getTopRight(bell), const Offset(784, 68));

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(tester.getTopRight(bell), const Offset(756, 68));
    },
  );

  testWidgets('only a new request moves the bell and reduced motion skips it', (
    tester,
  ) async {
    List<Matrix4> transforms() => [
      for (final widget in tester.widgetList<Transform>(
        find.descendant(
          of: find.byType(FloatingAttention),
          matching: find.byType(Transform),
        ),
      ))
        widget.transform,
    ];

    await tester.pumpWidget(host(count: 0));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 145));
    final moving = transforms().any((matrix) => !matrix.isIdentity());
    expect(moving, isTrue);
    await tester.pumpAndSettle();

    await tester.pumpWidget(host(count: 2, reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 145));
    expect(transforms().every((matrix) => matrix.isIdentity()), isTrue);
  });
}
