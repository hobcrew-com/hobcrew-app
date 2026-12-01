import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/ui/vibee_connection.dart';

const _profile = 'ai-weekly-research';

class _VibeeHttp extends HermesHttp {
  _VibeeHttp() : super(baseUrl: Uri.parse('https://crew.example.com'));

  String status = 'connect';
  String authUrl = 'https://vibee.one/oauth/authorize?state=example';

  void _check(String path, Map<String, String>? query) {
    expect(path, '/api/hobcrew/vibee');
    expect(query, {'profile': _profile});
  }

  @override
  Future<dynamic> getJson(String path, {Map<String, String>? query}) async {
    _check(path, query);
    return {'status': status};
  }

  @override
  Future<dynamic> postJson(
    String path,
    Object? body, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _check(path, query);
    status = 'pending';
    return {'status': status, 'authorization_url': authUrl};
  }

  @override
  Future<dynamic> deleteJson(String path, {Map<String, String>? query}) async {
    _check(path, query);
    status = 'retry';
    return {'status': status};
  }
}

void main() {
  testWidgets('opens Vibee and only reports success after status is verified', (
    tester,
  ) async {
    final http = _VibeeHttp();
    Uri? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VibeeConnection(
            http: http,
            profile: _profile,
            openBrowser: (url) async {
              opened = url;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Připojit Vibee'));
    await tester.pump();
    expect(opened?.host, 'vibee.one');
    expect(find.text('Vibee je připojené.'), findsNothing);
    http.status = 'connected';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Vibee je připojené.'), findsOneWidget);
  });

  testWidgets('supports cancellation and blocks a foreign authorization URL', (
    tester,
  ) async {
    final http = _VibeeHttp();
    var launches = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VibeeConnection(
            http: http,
            profile: _profile,
            openBrowser: (_) async {
              launches++;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Připojit Vibee'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.text('Připojení se nedokončilo.'), findsOneWidget);
    http.authUrl = 'https://other.example/oauth/authorize';
    await tester.tap(find.text('Znovu'));
    await tester.pump();
    expect(launches, 1);
    expect(find.text('Připojení se nedokončilo.'), findsOneWidget);
  });
}
