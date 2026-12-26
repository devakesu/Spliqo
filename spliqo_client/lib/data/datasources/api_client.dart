import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:spliqo/core/config/app_config.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:uuid/uuid.dart';

/// Descriptor for a single multipart file upload with explicit MIME type.
class MultipartUploadFile {
  const new({
    required this.bytes,
    required this.filename,
    required this.mimeType,
  });

  final List<int> bytes;
  final String filename;
  final String mimeType;
}

/// HTTP Client for FastAPI Backend path adhering to Section 13 & 15.4 of Standards:
/// 1. Correlation and request IDs on every request.
/// 2. Automatic bearer token header injection.
/// 3. Idempotency-Key support for mutations.
/// 4. Maps standard error envelope directly to Failure objects.
class ApiClient {
  new({
    http.Client? httpClient,
    String? baseUrl,
    this.tokenProvider,
    this.onTokenExpired,
  }) : _httpClient = httpClient ?? http.Client(),
       _baseUrl = baseUrl ?? AppConfig.current.backendUrl;

  final http.Client _httpClient;
  final String _baseUrl;
  final Future<String?> Function()? tokenProvider;
  final Future<String?> Function()? onTokenExpired;
  final Uuid _uuid = const Uuid();
  Future<String?>? _refreshInFlight;

  /// Releases the underlying HTTP client socket pool.
  void close() => _httpClient.close();

  Uri _buildUri(String path) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$_baseUrl/v1$cleanPath');
  }

  Future<Map<String, String>> _headers({
    required String requestId,
    String? idempotencyKey,
    String? tokenOverride,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-Request-ID': requestId,
    };

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }

    if (tokenOverride != null && tokenOverride.isNotEmpty) {
      headers['Authorization'] = 'Bearer $tokenOverride';
    } else if (tokenProvider != null) {
      final token = await tokenProvider!();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    return headers;
  }

  /// Deduplicates concurrent token refresh attempts across simultaneous 401s.
  Future<String?> _refreshTokenSingleFlight() {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }
    final callback = onTokenExpired;
    if (callback == null) {
      return Future<String?>.value();
    }
    final future = () async {
      try {
        return await callback();
      } on Object catch (e, st) {
        AppLogger.recordError(e, st, context: 'api_token_refresh_failed');
        return null;
      } finally {
        _refreshInFlight = null;
      }
    }();
    _refreshInFlight = future;
    return future;
  }

  /// Sends a request with single-flight 401 token refresh and at most one retry.
  Future<http.Response> _sendWithAuthRetry(
    Future<http.Response> Function(Map<String, String> headers) send, {
    required String method,
    required String path,
    required String requestId,
    String? idempotencyKey,
  }) async {
    final headers = await _headers(
      requestId: requestId,
      idempotencyKey: idempotencyKey,
    );
    var response = await send(headers);

    if (response.statusCode == 401 && onTokenExpired != null) {
      final newToken = await _refreshTokenSingleFlight();
      if (newToken != null && newToken.isNotEmpty) {
        final retryHeaders = await _headers(
          requestId: requestId,
          idempotencyKey: idempotencyKey,
          tokenOverride: newToken,
        );
        response = await send(retryHeaders);
      }
    }

    _handleErrorResponse(
      response,
      method: method,
      path: path,
      requestId: requestId,
    );
    return response;
  }

  void _handleErrorResponse(
    http.Response response, {
    required String method,
    required String path,
    required String requestId,
  }) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    final attrs = <String, Object?>{
      'method': method,
      'path': path,
      'status_code': response.statusCode,
      'request_id': requestId,
    };

    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final failure = Failure.fromJson(decoded);
      if (response.statusCode >= 500) {
        AppLogger.error('api_http_error', attributes: attrs);
      } else {
        AppLogger.warning(
          'api_http_rejection',
          attributes: <String, Object?>{...attrs, 'code': failure.code},
        );
      }
      throw failure;
    } on FormatException {
      // SECURITY (STANDARDS.md §15.4): Never surface raw HTTP bodies to users.
      if (response.statusCode >= 500) {
        AppLogger.error('api_malformed_error_response', attributes: attrs);
      } else {
        AppLogger.warning('api_malformed_error_response', attributes: attrs);
      }
      throw Failure(
        code: 'http_${response.statusCode}',
        message:
            'Server returned an unexpected response (HTTP ${response.statusCode}).',
      );
    }
  }

  Never _handleNetworkError(
    Object error,
    StackTrace stackTrace, {
    required String method,
    required String path,
    required String requestId,
  }) {
    AppLogger.recordError(
      error,
      stackTrace,
      context: 'api_network_error',
      extras: <String, Object?>{
        'method': method,
        'path': path,
        'request_id': requestId,
      },
    );
    throw Failure.network(
      'Please check your internet connection and try again.',
    );
  }

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final requestId = _uuid.v4();
    try {
      final baseUri = _buildUri(path);
      final uri = (queryParameters != null && queryParameters.isNotEmpty)
          ? baseUri.replace(queryParameters: queryParameters)
          : baseUri;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 30)),
        method: 'GET',
        path: path,
        requestId: requestId,
      );
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'GET',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final requestId = _uuid.v4();
    try {
      final baseUri = _buildUri(path);
      final uri = (queryParameters != null && queryParameters.isNotEmpty)
          ? baseUri.replace(queryParameters: queryParameters)
          : baseUri;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 30)),
        method: 'GET',
        path: path,
        requestId: requestId,
      );
      return jsonDecode(response.body) as List<dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'GET',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<List<dynamic>> putList(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .put(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 30)),
        method: 'PUT',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      return jsonDecode(response.body) as List<dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'PUT',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .post(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 30)),
        method: 'POST',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'POST',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .put(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 30)),
        method: 'PUT',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'PUT',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .patch(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 30)),
        method: 'PATCH',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'PATCH',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    String? idempotencyKey,
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        (headers) => _httpClient
            .delete(uri, headers: headers)
            .timeout(const Duration(seconds: 30)),
        method: 'DELETE',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      if (response.body.isEmpty) {
        return const <String, dynamic>{};
      }
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'DELETE',
        path: path,
        requestId: requestId,
      );
    }
  }

  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<int> fileBytes,
    required String filename,
    required String fieldName,
    Map<String, String>? fields,
  }) async {
    return await postMultipartFiles(
      path,
      files: [
        MultipartUploadFile(
          bytes: fileBytes,
          filename: filename,
          mimeType: filename.toLowerCase().endsWith('.png')
              ? 'image/png'
              : filename.toLowerCase().endsWith('.webp')
              ? 'image/webp'
              : filename.toLowerCase().endsWith('.pdf')
              ? 'application/pdf'
              : 'image/jpeg',
        ),
      ],
      fieldName: fieldName,
      fields: fields,
    );
  }

  /// Uploads one or more files in a multipart POST with explicit MIME types
  /// and optional `Idempotency-Key` header.
  Future<Map<String, dynamic>> postMultipartFiles(
    String path, {
    required List<MultipartUploadFile> files,
    String fieldName = 'files',
    Map<String, String>? fields,
    String? idempotencyKey,
    Duration timeout = const Duration(seconds: 65),
  }) async {
    final requestId = _uuid.v4();
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        (headers) async {
          final request = http.MultipartRequest('POST', uri);
          final multipartHeaders = Map<String, String>.from(headers)
            ..remove('Content-Type'); // Let multipart set boundary
          request.headers.addAll(multipartHeaders);

          if (fields != null) {
            request.fields.addAll(fields);
          }

          for (final file in files) {
            request.files.add(
              http.MultipartFile.fromBytes(
                fieldName,
                file.bytes,
                filename: file.filename,
                contentType: http.MediaType.parse(file.mimeType),
              ),
            );
          }

          final streamedResponse = await _httpClient
              .send(request)
              .timeout(timeout);
          return await http.Response.fromStream(streamedResponse);
        },
        method: 'POST',
        path: path,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e, st) {
      _handleNetworkError(
        e,
        st,
        method: 'POST',
        path: path,
        requestId: requestId,
      );
    }
  }
}
