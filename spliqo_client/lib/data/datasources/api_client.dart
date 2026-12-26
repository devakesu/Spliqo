import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:spliqo/core/config/app_config.dart';
import 'package:spliqo/core/errors/failures.dart';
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
  new({http.Client? httpClient, String? baseUrl, this.tokenProvider})
    : _httpClient = httpClient ?? http.Client(),
      _baseUrl = baseUrl ?? AppConfig.current.backendUrl;

  final http.Client _httpClient;
  final String _baseUrl;
  final Future<String?> Function()? tokenProvider;
  final Uuid _uuid = const Uuid();

  Uri _buildUri(String path) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$_baseUrl/v1$cleanPath');
  }

  Future<Map<String, String>> _headers({String? idempotencyKey}) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-Request-ID': _uuid.v4(),
    };

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }

    if (tokenProvider != null) {
      final token = await tokenProvider!();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    return headers;
  }

  void _handleErrorResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      throw Failure.fromJson(decoded);
    } on FormatException {
      throw Failure(
        code: 'http_${response.statusCode}',
        message:
            'Server returned HTTP ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    try {
      final baseUri = _buildUri(path);
      final uri = (queryParameters != null && queryParameters.isNotEmpty)
          ? baseUri.replace(queryParameters: queryParameters)
          : baseUri;
      final headers = await _headers();
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<List<dynamic>> getList(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    try {
      final baseUri = _buildUri(path);
      final uri = (queryParameters != null && queryParameters.isNotEmpty)
          ? baseUri.replace(queryParameters: queryParameters)
          : baseUri;
      final headers = await _headers();
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as List<dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<List<dynamic>> putList(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    try {
      final uri = _buildUri(path);
      final headers = await _headers(idempotencyKey: idempotencyKey);
      final response = await _httpClient
          .put(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as List<dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    try {
      final uri = _buildUri(path);
      final headers = await _headers(idempotencyKey: idempotencyKey);
      final response = await _httpClient
          .post(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    try {
      final uri = _buildUri(path);
      final headers = await _headers(idempotencyKey: idempotencyKey);
      final response = await _httpClient
          .put(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    try {
      final uri = _buildUri(path);
      final headers = await _headers(idempotencyKey: idempotencyKey);
      final response = await _httpClient
          .patch(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    String? idempotencyKey,
  }) async {
    try {
      final uri = _buildUri(path);
      final headers = await _headers(idempotencyKey: idempotencyKey);
      final response = await _httpClient
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 30));

      _handleErrorResponse(response);
      if (response.body.isEmpty) {
        return const <String, dynamic>{};
      }
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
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
    try {
      final uri = _buildUri(path);
      final request = http.MultipartRequest('POST', uri);

      final headers = await _headers(idempotencyKey: idempotencyKey);
      headers.remove('Content-Type'); // Let multipart set boundary
      request.headers.addAll(headers);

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

      final streamedResponse = await request.send().timeout(timeout);
      final response = await http.Response.fromStream(streamedResponse);

      _handleErrorResponse(response);
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on Failure {
      rethrow;
    } on Object catch (e) {
      throw Failure.network(e.toString());
    }
  }
}
