import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/env.dart';

/// Shared HTTP client for the FastAPI backend.
final dioProvider = Provider<Dio>((ref) {
  final env = ref.watch(envProvider);
  final dio = Dio(
    BaseOptions(
      baseUrl: env.apiBaseUrl.toString(),
      connectTimeout: const Duration(seconds: 5),
      // Menu uploads send several full-size photos.
      sendTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 30),
      contentType: Headers.jsonContentType,
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

/// Error surfaced to the UI. Wraps transport failures and FastAPI's
/// `{"detail": ...}` error bodies.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  factory ApiException.fromDio(DioException e) {
    final response = e.response;
    if (response == null) {
      return ApiException(switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => 'The server is not responding.',
        DioExceptionType.cancel => 'Request cancelled.',
        _ => 'Cannot reach the server. Check Wi-Fi and the server address.',
      });
    }
    return ApiException(
      _detailMessage(response.data) ?? 'Server error (${response.statusCode}).',
      statusCode: response.statusCode,
    );
  }

  final String message;
  final int? statusCode;

  bool get isConflict => statusCode == 409;

  /// FastAPI uses a string `detail` for HTTPException and a list of
  /// `{loc, msg, type}` objects for 422 validation errors.
  static String? _detailMessage(Object? data) {
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is String && detail.isNotEmpty) return detail;
    if (detail is List) {
      final messages = detail
          .whereType<Map>()
          .map((d) => d['msg'])
          .whereType<String>()
          .toList();
      if (messages.isNotEmpty) return messages.join('\n');
    }
    return null;
  }

  @override
  String toString() => 'ApiException(${statusCode ?? 'no response'}): $message';
}
