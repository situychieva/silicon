import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/core/api/api_client.dart';

DioException _withResponse(int status, Object? data) {
  final options = RequestOptions(path: '/x');
  return DioException.badResponse(
    statusCode: status,
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: status, data: data),
  );
}

void main() {
  group('ApiException.fromDio', () {
    test('uses FastAPI string detail', () {
      final e = ApiException.fromDio(
        _withResponse(409, {'detail': 'Merchant already has inventory'}),
      );
      expect(e.message, 'Merchant already has inventory');
      expect(e.statusCode, 409);
      expect(e.isConflict, isTrue);
    });

    test('joins FastAPI 422 validation messages', () {
      final e = ApiException.fromDio(
        _withResponse(422, {
          'detail': [
            {
              'loc': ['body', 'name'],
              'msg': 'Field required',
              'type': 'missing',
            },
            {
              'loc': ['body', 'price'],
              'msg': 'Input should be a valid integer',
            },
          ],
        }),
      );
      expect(e.message, 'Field required\nInput should be a valid integer');
    });

    test('falls back to status code for non-JSON bodies', () {
      final e = ApiException.fromDio(
        _withResponse(500, 'Internal Server Error'),
      );
      expect(e.message, 'Server error (500).');
    });

    test('explains unreachable server without a response', () {
      final e = ApiException.fromDio(
        DioException.connectionError(
          requestOptions: RequestOptions(path: '/x'),
          reason: 'refused',
        ),
      );
      expect(e.statusCode, isNull);
      expect(e.message, contains('Cannot reach the server'));
    });

    test('reports timeouts', () {
      final e = ApiException.fromDio(
        DioException.connectionTimeout(
          timeout: const Duration(seconds: 5),
          requestOptions: RequestOptions(path: '/x'),
        ),
      );
      expect(e.message, 'The server is not responding.');
    });
  });
}
