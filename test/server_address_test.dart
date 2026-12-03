import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/server_address.dart';

void main() {
  test('HTTPS keeps the explicit port and base path', () {
    final address = parseServerAddress(
      ' https://crew.example.com:8443/hermes ',
    );
    expect(address.host, 'crew.example.com');
    expect(address.port, 8443);
    expect(address.path, '/hermes');
  });

  test('HTTPS is required for server addresses outside numeric loopback', () {
    for (final address in [
      'http://crew.example.com',
      'http://192.168.1.10:8765',
      'http://10.0.2.2:8765',
      'http://localhost:8765',
      'http://127.0.0.1.example.com:8765',
      'http://0.0.0.0:8765',
    ]) {
      expect(
        () => parseServerAddress(address),
        throwsA(ServerAddressProblem.insecure),
        reason: address,
      );
    }
    for (final address in [
      'crew.example.com',
      'file:///path',
      'https://user@crew.example.com',
    ]) {
      expect(
        () => parseServerAddress(address),
        throwsA(ServerAddressProblem.invalid),
        reason: address,
      );
    }
  });

  test('numeric loopback is limited to the local HTTP exception', () {
    for (final address in [
      Uri.parse('http://127.0.0.1:8765'),
      Uri.parse('http://[::1]:8765'),
    ]) {
      expect(parseServerAddress(address.toString()), address);
      expect(
        () => requireServerAddress(address, allowLoopbackHttp: false),
        throwsA(ServerAddressProblem.insecure),
      );
    }
  });

  test('HTTP clients reject unsafe server addresses themselves', () {
    final address = Uri.parse('http://crew.example.com');
    expect(
      () => HermesHttp(baseUrl: address),
      throwsA(ServerAddressProblem.insecure),
    );
    expect(
      () => HermesHttp.demo(baseUrl: address),
      throwsA(ServerAddressProblem.insecure),
    );
  });

  test('a WebSocket upgrade stops at a redirect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    server.listen((request) async {
      paths.add(request.uri.path);
      if (request.uri.path == '/api/ws') {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '/moved');
      }
      await request.response.close();
    });

    final client = HermesHttp(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(client.close);

    await expectLater(
      client.connectSocket('fixture'),
      throwsA(isA<WebSocketException>()),
    );
    expect(paths, ['/api/ws']);
  });
}
