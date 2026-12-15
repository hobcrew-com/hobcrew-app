import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Alternate real loopback I/O with the widget clock until the response is
/// acknowledged. End the test connection so no idle socket timer survives.
Future<void> expectReadsSent(
  WidgetTester tester,
  AppState app,
  bool Function() received,
) async {
  final prefs = await SharedPreferences.getInstance();
  final key = 'local::${app.serverUrl}::${app.username}::pendingReads';
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (received() && prefs.getString(key) == '{}') break;
  }
  expect(received(), isTrue);
  expect(prefs.getString(key), '{}');
  app.http?.close();
}
