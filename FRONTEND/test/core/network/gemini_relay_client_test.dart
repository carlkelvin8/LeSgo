import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lesgo/core/network/gemini_relay_client.dart';

void main() {
  const googleUrl =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';

  test('redirects generateContent to the backend relay with the bearer token only', () async {
    late http.Request seen;
    final client = GeminiRelayClient(
      baseUrl: 'https://api.example.com/api/',
      tokenProvider: () => 'user-token',
      inner: MockClient((request) async {
        seen = request;
        return http.Response(jsonEncode({'candidates': []}), 200);
      }),
    );

    final response = await client.post(
      Uri.parse(googleUrl),
      headers: {'x-goog-api-key': 'MUST-NOT-LEAK', 'x-goog-api-client': 'dart'},
      body: jsonEncode({'contents': []}),
    );

    expect(response.statusCode, 200);
    expect(
      seen.url.toString(),
      'https://api.example.com/api/v1/assistant/gemini/gemini-2.5-flash',
    );
    expect(seen.headers['authorization'], 'Bearer user-token');
    expect(seen.headers.containsKey('x-goog-api-key'), isFalse);
    expect(seen.headers.containsKey('x-goog-api-client'), isFalse);
    expect(seen.body, jsonEncode({'contents': []}));
  });

  test('refuses to send anything when signed out', () async {
    var called = false;
    final client = GeminiRelayClient(
      baseUrl: 'https://api.example.com/api',
      tokenProvider: () => null,
      inner: MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      }),
    );

    await expectLater(
      client.post(Uri.parse(googleUrl), body: '{}'),
      throwsA(isA<StateError>()),
    );
    expect(called, isFalse);
  });

  test('only generateContent is relayed (no arbitrary URL forwarding)', () async {
    final client = GeminiRelayClient(
      baseUrl: 'https://api.example.com/api',
      tokenProvider: () => 'user-token',
      inner: MockClient((_) async => http.Response('{}', 200)),
    );

    expect(client.relayUriFor(Uri.parse('https://evil.example/v1/secrets')), isNull);
    expect(
      client.relayUriFor(Uri.parse('https://x/v1beta/models/gemini-2.0-flash:streamGenerateContent')),
      isNull,
    );
    await expectLater(
      client.post(Uri.parse('https://evil.example/anything'), body: '{}'),
      throwsA(isA<UnsupportedError>()),
    );
  });
}
