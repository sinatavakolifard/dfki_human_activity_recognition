import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:har_app/services/har_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory tmp;
  late File csv;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('har_api_test');
    csv = File('${tmp.path}/s.csv')..writeAsStringSync('timestamp_ms\n0\n');
  });

  tearDown(() => tmp.delete(recursive: true));

  HarApi apiReturning(int status, {List<http.BaseRequest>? seen}) => HarApi(
        baseUrl: 'http://test',
        apiKey: 'k',
        deviceSecret: 'device-secret',
        client: MockClient((req) async {
          seen?.add(req);
          return http.Response('{}', status);
        }),
      );

  Future<void> upload(HarApi api) => api.uploadSession(
        sessionId: 's1',
        userId: 'u1',
        startedAt: DateTime.utc(2026),
        duration: const Duration(seconds: 1),
        sampleCount: 1,
        targetHz: 34,
        csvFile: csv,
      );

  group('uploadSession', () {
    test('succeeds on 201 (new session)', () async {
      final seen = <http.BaseRequest>[];
      await upload(apiReturning(201, seen: seen));
      expect(seen.single.url.path, '/v1/sessions');
      expect(seen.single.headers['X-API-Key'], 'k');
      expect(seen.single.headers['X-Device-Secret'], 'device-secret');
    });

    test('succeeds on 200 (server already has this session)', () async {
      await upload(apiReturning(200));
    });

    test('throws on 409 (id taken by different content)', () async {
      expect(
        upload(apiReturning(409)),
        throwsA(isA<HarApiException>()
            .having((e) => e.statusCode, 'statusCode', 409)),
      );
    });
  });

  group('deleteUser', () {
    test('hits DELETE /v1/users/{id}', () async {
      final seen = <http.BaseRequest>[];
      await apiReturning(204, seen: seen).deleteUser('u1');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/v1/users/u1');
      expect(seen.single.headers['X-Device-Secret'], 'device-secret');
    });

    test('treats 404 as already deleted', () async {
      await apiReturning(404).deleteUser('u1');
    });

    test('throws on server error', () async {
      expect(
        apiReturning(500).deleteUser('u1'),
        throwsA(isA<HarApiException>()),
      );
    });
  });

  test('every user-scoped request carries both keys', () async {
    final seen = <http.BaseRequest>[];
    final api = apiReturning(204, seen: seen);
    await api.upsertUser(userId: 'u1', ageYears: 30);
    await api.deleteSession('s1');
    await api.deleteUser('u1');
    expect(seen, hasLength(3));
    for (final req in seen) {
      expect(req.headers['X-API-Key'], 'k', reason: req.url.path);
      expect(req.headers['X-Device-Secret'], 'device-secret',
          reason: req.url.path);
    }
  });
}
