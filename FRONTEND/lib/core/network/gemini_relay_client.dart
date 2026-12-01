import 'package:http/http.dart' as http;

/// HTTP client that sends `google_generative_ai` requests to the LeSgo backend
/// relay (`POST /v1/assistant/gemini/{model}`) instead of Google directly.
///
/// The Gemini API key lives only on the server. The app authenticates with its
/// normal bearer token, so nothing extractable from the app binary can be used
/// to spend the project's Gemini quota.
class GeminiRelayClient extends http.BaseClient {
  GeminiRelayClient({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? inner,
  }) : _inner = inner ?? http.Client();

  /// API base including the `/api` segment, e.g. `https://host/api`.
  final String baseUrl;

  /// Returns the current bearer token, or null when signed out.
  final String? Function() tokenProvider;

  final http.Client _inner;

  static final RegExp _generatePath = RegExp(
    r'/models/([A-Za-z0-9.\-]+):generateContent$',
  );

  /// Maps a Google generateContent URL to the relay URL, or null if the request
  /// is not one the relay supports.
  Uri? relayUriFor(Uri original) {
    final match = _generatePath.firstMatch(original.path);
    if (match == null) return null;
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base/v1/assistant/gemini/${match.group(1)}');
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final target = relayUriFor(request.url);
    if (target == null) {
      throw UnsupportedError(
        'Only generateContent is relayed (got ${request.url.path})',
      );
    }

    final token = tokenProvider();
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to use the assistant');
    }

    final body = await request.finalize().toBytes();
    final relayed = http.Request('POST', target)
      ..headers['content-type'] = 'application/json'
      ..headers['accept'] = 'application/json'
      ..headers['authorization'] = 'Bearer $token'
      ..bodyBytes = body;

    // Deliberately do NOT forward x-goog-api-key or any other original header.
    return _inner.send(relayed);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
