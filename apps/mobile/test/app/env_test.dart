import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/app/env.dart';

void main() {
  group('Env.parse', () {
    test('parses live mode and LAN base URL', () {
      final env = Env.parse(
        apiMode: 'live',
        apiBaseUrl: 'http://192.168.1.20:8000',
      );
      expect(env.apiMode, ApiMode.live);
      expect(env.apiBaseUrl.host, '192.168.1.20');
      expect(env.apiBaseUrl.port, 8000);
    });

    test('rejects unknown mode instead of silently falling back', () {
      expect(
        () => Env.parse(apiMode: 'prod', apiBaseUrl: 'http://localhost:8000'),
        throwsFormatException,
      );
    });

    test('rejects base URL without scheme or host', () {
      for (final bad in ['192.168.1.20:8000', 'localhost', 'ftp://x', '']) {
        expect(
          () => Env.parse(apiMode: 'fake', apiBaseUrl: bad),
          throwsFormatException,
          reason: bad,
        );
      }
    });

    test('derives ws/wss base from http/https', () {
      expect(
        Env.parse(
          apiMode: 'live',
          apiBaseUrl: 'http://10.0.0.5:8000',
        ).wsBaseUrl.toString(),
        'ws://10.0.0.5:8000',
      );
      expect(
        Env.parse(
          apiMode: 'live',
          apiBaseUrl: 'https://pc.example.com',
        ).wsBaseUrl.scheme,
        'wss',
      );
    });

    test('resolves backend-relative media paths', () {
      final env = Env.parse(
        apiMode: 'live',
        apiBaseUrl: 'http://10.0.0.5:8000',
      );
      expect(
        env.resolve('/media/products/7/thumb.jpg').toString(),
        'http://10.0.0.5:8000/media/products/7/thumb.jpg',
      );
      expect(
        env.resolve('https://cdn.example.com/a.jpg').toString(),
        'https://cdn.example.com/a.jpg',
      );
    });
  });
}
