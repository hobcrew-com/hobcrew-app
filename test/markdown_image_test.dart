import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show debugNetworkImageHttpClientProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/ui/message_links.dart';

class _RecordingImageClient extends Fake implements HttpClient {
  final requests = <Uri>[];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    throw const SocketException('No external network in the test');
  }
}

void main() {
  testWidgets('a Markdown preview only loads the explicitly chosen image', (
    tester,
  ) async {
    const first = 'https://first.example.test:8443/preview.png';
    const next = 'https://next.example.test/preview.png';
    final message = ValueNotifier('![Preview]($first)');
    addTearDown(message.dispose);

    final client = _RecordingImageClient();
    debugNetworkImageHttpClientProvider = () => client;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: message,
              builder: (_, data, _) => MessageMarkdown(data: data),
            ),
          ),
        ),
      );

      final strings = Strings.current;
      expect(find.text('Preview'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(client.requests, isEmpty);
      await tester.tap(
        find.widgetWithText(
          TextButton,
          strings.loadRemoteImageFrom('first.example.test:8443'),
        ),
      );
      await tester.pump();

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, const NetworkImage(first));
      expect(image.semanticLabel, 'Preview');
      expect(client.requests, [Uri.parse(first)]);

      message.value = '![Updated preview]($next)';
      await tester.pumpAndSettle();
      expect(
        tester.widget<Image>(find.byType(Image)).image,
        const NetworkImage(first),
      );

      final dialog = tester.element(find.byType(AlertDialog));
      await tester.tap(
        find.widgetWithText(
          TextButton,
          MaterialLocalizations.of(dialog).closeButtonLabel,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.text('Updated preview'), findsOneWidget);
      expect(
        find.widgetWithText(
          TextButton,
          strings.loadRemoteImageFrom('next.example.test'),
        ),
        findsOneWidget,
      );
      expect(client.requests, [Uri.parse(first)]);
    } finally {
      debugNetworkImageHttpClientProvider = null;
    }
  });

  testWidgets('unsupported Markdown image sources render as plain text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MessageMarkdown(
            data:
                '![File preview](file:///preview.png)\n\n'
                '![Relative preview](//example.test/preview.png)',
          ),
        ),
      ),
    );

    expect(find.text('File preview'), findsOneWidget);
    expect(find.text('Relative preview'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });
}
