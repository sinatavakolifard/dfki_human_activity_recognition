import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:har_app/models/session.dart';
import 'package:har_app/services/har_api.dart';
import 'package:har_app/services/storage_service.dart';
import 'package:har_app/services/upload_queue.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late StorageService storage;
  // Requests the fake server saw, as "METHOD path".
  late List<String> seen;
  // Status the fake server answers POST /v1/sessions with, per session id
  // (default 201). Mutable so a test can let a retry succeed.
  late Map<String, int> uploadStatus;
  // Completed by a test to hold a POST /v1/sessions open.
  Completer<void>? gate;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('upload_queue_test');
    SharedPreferences.setMockInitialValues({});
    storage = await StorageService.create(
      endpoint: const BackendEndpoint(baseUrl: 'http://test', apiKey: 'k'),
    );
    await storage.ensureUserProfile();
    await storage.setUploadOptIn(true);
    seen = [];
    uploadStatus = {};
    gate = null;
  });

  tearDown(() => tmp.delete(recursive: true));

  UploadQueue makeQueue({Duration minBackoff = const Duration(minutes: 1)}) {
    return UploadQueue(
      storage,
      minBackoff: minBackoff,
      fileFor: (s) async => File('${tmp.path}/${s.sessionId}.csv'),
      apiFactory: (c) => HarApi(
        baseUrl: c.baseUrl,
        apiKey: c.apiKey,
        deviceSecret: c.deviceSecret,
        client: MockClient((req) async {
          seen.add('${req.method} ${req.url.path}');
          if (req.method == 'POST') {
            await gate?.future;
            final body = String.fromCharCodes(req.bodyBytes);
            final id = RegExp(r'"id":"([^"]+)"').firstMatch(body)!.group(1)!;
            return http.Response('{}', uploadStatus[id] ?? 201);
          }
          return http.Response('{}', 200);
        }),
      ),
    );
  }

  Future<SessionMetadata> addSession(String id, {int minutesAgo = 0}) async {
    File('${tmp.path}/$id.csv').writeAsStringSync('timestamp_ms\n0\n');
    final start = DateTime.now().subtract(Duration(minutes: minutesAgo));
    final s = SessionMetadata(
      sessionId: id,
      userId: storage.userProfile!.userId,
      startedAt: start,
      endedAt: start.add(const Duration(seconds: 5)),
      sampleCount: 1,
      targetHz: 34,
      relativePath: 'sessions/$id.csv',
    );
    await storage.addSession(s);
    return s;
  }

  bool isUploaded(String id) =>
      storage.listSessions().firstWhere((s) => s.sessionId == id).isUploaded;

  int posts() => seen.where((r) => r == 'POST /v1/sessions').length;

  Future<void> settle(UploadQueue q) async {
    await Future<void>.delayed(Duration.zero);
    await q.idle();
  }

  test('upload marks the session uploaded and emits an event', () async {
    final q = makeQueue();
    final s = await addSession('a');
    final events = <UploadEvent>[];
    q.events.listen(events.add);

    await q.upload(s);
    await Future<void>.delayed(Duration.zero);

    expect(isUploaded('a'), isTrue);
    expect(seen, ['PUT /v1/users/${s.userId}', 'POST /v1/sessions']);
    expect(events.single.succeeded, isTrue);
    q.dispose();
  });

  test('a pass uploads every pending session', () async {
    final q = makeQueue();
    await addSession('a', minutesAgo: 2);
    await addSession('b', minutesAgo: 1);

    q.kick();
    await settle(q);

    expect(isUploaded('a'), isTrue);
    expect(isUploaded('b'), isTrue);
    expect(q.pending(), isEmpty);
    q.dispose();
  });

  test('a failed upload is retried after the backoff', () async {
    final q = makeQueue(minBackoff: const Duration(milliseconds: 20));
    final s = await addSession('a');
    uploadStatus['a'] = 503;

    await expectLater(q.upload(s), throwsA(isA<HarApiException>()));
    expect(q.hasScheduledRetry, isTrue);

    uploadStatus['a'] = 201;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await q.idle();

    expect(isUploaded('a'), isTrue);
    expect(posts(), 2);
    q.dispose();
  });

  test('backoff doubles while the server keeps failing', () async {
    final q = makeQueue(minBackoff: const Duration(milliseconds: 50));
    await addSession('a');
    uploadStatus['a'] = 500;
    final attempts = <DateTime>[];
    q.events.listen((_) => attempts.add(DateTime.now()));

    q.kick(); // attempt 1, then retries after ~50 ms and ~100 ms
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (attempts.length < 3 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    q.dispose();

    expect(attempts.length, greaterThanOrEqualTo(3));
    final first = attempts[1].difference(attempts[0]);
    final second = attempts[2].difference(attempts[1]);
    expect(first, greaterThanOrEqualTo(const Duration(milliseconds: 50)));
    expect(second, greaterThan(first));
  });

  for (final status in [409, 403]) {
    test(
      'a rejected session ($status) is skipped and does not block the rest',
      () async {
        final q = makeQueue(minBackoff: const Duration(milliseconds: 20));
        await addSession('bad', minutesAgo: 2);
        await addSession('good', minutesAgo: 1);
        uploadStatus['bad'] = status;

        q.kick();
        await settle(q);

        expect(isUploaded('good'), isTrue);
        expect(isUploaded('bad'), isFalse);
        expect(q.hasScheduledRetry, isFalse);
        expect(q.pending(), isEmpty);
        q.dispose();
      },
    );
  }

  test('concurrent uploads of one session send it once', () async {
    final q = makeQueue();
    final s = await addSession('a');
    gate = Completer<void>();

    final first = q.upload(s);
    final second = q.upload(s);
    q.kick(); // the pass joins the running upload too
    expect(q.isUploading('a'), isTrue);
    gate!.complete();
    await Future.wait([first, second]);
    await settle(q);

    expect(posts(), 1);
    expect(q.isUploading('a'), isFalse);
    q.dispose();
  });

  test('nothing runs while paused or with uploads turned off', () async {
    final q = makeQueue();
    await addSession('a');

    q.paused = true;
    q.kick();
    await settle(q);
    expect(seen, isEmpty);

    await storage.setUploadOptIn(false);
    q.paused = false; // unpausing kicks, but uploads are off
    await settle(q);
    expect(seen, isEmpty);

    await storage.setUploadOptIn(true);
    q.kick();
    await settle(q);
    expect(isUploaded('a'), isTrue);
    q.dispose();
  });

  test(
    'whileBlocked waits for a running upload and refuses new ones',
    () async {
      final q = makeQueue();
      final s = await addSession('a');
      gate = Completer<void>();
      final running = q.upload(s);

      var uploadedWhenActionRan = false;
      final delete = q.whileBlocked('a', () async {
        uploadedWhenActionRan = isUploaded('a');
        await expectLater(q.upload(s), throwsA(isA<UploadBlockedException>()));
        expect(q.pending(), isEmpty);
      });
      gate!.complete();
      await Future.wait([running, delete]);

      expect(uploadedWhenActionRan, isTrue);
      expect(posts(), 1);
      q.dispose();
    },
  );
}
