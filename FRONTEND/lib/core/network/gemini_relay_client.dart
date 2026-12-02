import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

/// HTTP client that sends `google_generative_ai` requests to the LeSgo backend
/// relay (`POST /v1/assistant/gemini/{model}`) instead of Google directly.
///
/// The Gemini API key lives only on the server. The app authenticates with its
/// normal bearer token, so nothing extractable from the app binary can be used
/// to spend the project's Gemini quota.
///
/// In the app the request travels through [dio] (the app's `DioClient.dio`), so
/// it gets the same certificate pinning and auth-refresh interceptors as every
/// other API call. A plain `http.Client` would bypass pinning while carrying the
/// user's bearer token (independent security review M3).
class GeminiRelayClient extends http.BaseClient {
  GeminiRelayClient({
    required this.baseUrl,
    required this.tokenProvider,
    Dio? dio,
    http.Client? inner,
  }) : _dio = dio,
       _inner = inner,
       assert(
         dio != null || inner != null,
         'Provide the pinned app Dio (production) or an http client (tests).',
       );

  /// API base including the `/api` segment, e.g. `https://host/api`.
  final String baseUrl;

  /// Returns the current bearer token, or null when signed out.
  final String? Function() tokenProvider;

  final Dio? _dio;
  final http.Client? _inner;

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
    // Deliberately do NOT forward x-goog-api-key or any other original header.
    final headers = <String, String>{
      'content-type': 'application/json',
      'accept': 'application/json',
      'authorization': 'Bearer $token',
    };

    final dio = _dio;
    if (dio != null) {
      final response = await dio.post<List<int>>(
        target.toString(),
        data: body,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          // Let google_generative_ai see the real status (quota, 503 fallback, ...).
          validateStatus: (_) => true,
        ),
      );
      final bytes = response.data ?? const <int>[];
      return http.StreamedResponse(
        Stream<List<int>>.value(bytes),
        response.statusCode ?? 502,
        contentLength: bytes.length,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }

    final relayed = http.Request('POST', target)
      ..headers.addAll(headers)
      ..bodyBytes = body;
    return _inner!.send(relayed);
  }

  @override
  void close() {
    _inner?.close();
    super.close();
  }
}
