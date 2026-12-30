import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geek_ledger_mobile/main.dart';
import 'package:geek_ledger_mobile/src/ledger_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

void main() {
  group('Server sync auth, epoch 409, default port, and unique IDs', () {
    test(
        'defaults serverUrl to port 3456, generates unique node/tx IDs, honors explicit nodeId, and upgrades legacy mobile-flutter',
        () {
      final tmpDir = Directory.systemTemp.createTempSync('ledger_node_id_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final today = getLocalTodayDateStr();

      final e1 = FlutterLedgerEngine();
      final e2 = FlutterLedgerEngine();
      expect(e1.serverUrl, 'http://127.0.0.1:3456');
      expect(e2.serverUrl, 'http://127.0.0.1:3456');
      expect(e1.hlc.nodeId, startsWith('mobile-'));
      expect(e2.hlc.nodeId, startsWith('mobile-'));
      expect(e1.hlc.nodeId, isNot('mobile-flutter'));
      expect(e1.hlc.nodeId, isNot(e2.hlc.nodeId));

      final tx1 = e1.recordManualTransaction(
        amount: '12.00',
        merchantOrNote: '早餐A',
        txDate: today,
      );
      final tx2 = e2.recordManualTransaction(
        amount: '12.00',
        merchantOrNote: '早餐B',
        txDate: today,
      );
      final tx1Id = (tx1['header'] as Map<String, dynamic>)['id'] as String;
      final tx2Id = (tx2['header'] as Map<String, dynamic>)['id'] as String;
      expect(tx1Id, startsWith('tx_'));
      expect(tx2Id, startsWith('tx_'));
      expect(tx1Id, isNot(tx2Id));

      // Explicit nodeId must be preserved even if disk has a different nodeId
      final explicitPath = '${tmpDir.path}/explicit.json';
      File(explicitPath).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'nodeId': 'mobile-disk-9999',
          'transactions': <dynamic>[],
        }),
      );
      final explicitEngine = FlutterLedgerEngine(
        nodeId: 'device-custom-1',
        storageFilePath: explicitPath,
      );
      expect(explicitEngine.hlc.nodeId, 'device-custom-1');

      // Legacy 'mobile-flutter' on disk upgrades once to a unique random mobile-* ID
      final legacyPath = '${tmpDir.path}/legacy.json';
      File(legacyPath).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'nodeId': 'mobile-flutter',
          'transactions': <dynamic>[],
        }),
      );
      final upgraded = FlutterLedgerEngine(storageFilePath: legacyPath);
      expect(upgraded.hlc.nodeId, startsWith('mobile-'));
      expect(upgraded.hlc.nodeId, isNot('mobile-flutter'));
      upgraded.saveToDisk();

      final reloaded = FlutterLedgerEngine(storageFilePath: legacyPath);
      expect(reloaded.hlc.nodeId, upgraded.hlc.nodeId);
    });

    test(
        'sends X-API-Key and X-Node-Id headers across sync endpoints, omits empty API key, and never exports serverApiKey in backups',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ledger_apikey_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final statePath = '${tmpDir.path}/state.json';

      final recordedCalls =
          <({String path, Map<String, String>? headers, Map<String, dynamic> body})>[];

      Future<Map<String, dynamic>> mockPost(
        Uri uri,
        Map<String, dynamic> body, {
        Map<String, String>? headers,
      }) async {
        recordedCalls.add((path: uri.path, headers: headers, body: body));
        if (uri.path == '/api/sync/exchange') {
          return <String, dynamic>{
            'serverEpochId': 'epoch_1',
            'appliedCount': (body['ops'] as List<dynamic>).length,
            'serverOps': <dynamic>[],
            'conflicts': <dynamic>[],
          };
        }
        if (uri.path == '/api/conflicts/cf_9/resolve') {
          return <String, dynamic>{'conflicts': <dynamic>[]};
        }
        if (uri.path == '/api/sync/reseed') {
          return <String, dynamic>{
            'restored': true,
            'serverEpochId': 'epoch_reseeded',
            'oplogCount': 0,
            'backupSnapshotId': 'snap_pre_reseed_1',
          };
        }
        throw StateError('Unexpected path: ${uri.path}');
      }

      final engine = FlutterLedgerEngine(
        storageFilePath: statePath,
        nodeId: 'mobile-test-01',
        httpPost: mockPost,
      );

      // Empty API key: X-API-Key omitted, X-Node-Id still sent
      await engine.syncWithServer();
      expect(recordedCalls.last.headers?['X-Node-Id'], 'mobile-test-01');
      expect(recordedCalls.last.headers?.containsKey('X-API-Key'), isFalse);

      // With API key: sent on exchange, resolveConflict, pullFromServerReset, pushLocalBundleToServer
      engine.serverApiKey = 'super-secret-main-key';
      await engine.syncWithServer();
      expect(
        recordedCalls.last.headers?['X-API-Key'],
        'super-secret-main-key',
      );
      expect(recordedCalls.last.body['expectedServerEpochId'], 'epoch_1');

      await engine.resolveConflict('cf_9', 'KEEP_WINNER');
      expect(recordedCalls[2].path, '/api/conflicts/cf_9/resolve');
      expect(
        recordedCalls[2].headers?['X-API-Key'],
        'super-secret-main-key',
      );
      expect(recordedCalls[3].path, '/api/sync/exchange');
      expect(
        recordedCalls[3].headers?['X-API-Key'],
        'super-secret-main-key',
      );

      await engine.pullFromServerReset();
      expect(recordedCalls.last.path, '/api/sync/exchange');
      expect(
        recordedCalls.last.body.containsKey('expectedServerEpochId'),
        isFalse,
      );
      expect(
        recordedCalls.last.headers?['X-API-Key'],
        'super-secret-main-key',
      );

      final pushRes = await engine.pushLocalBundleToServer();
      expect(recordedCalls.last.path, '/api/sync/reseed');
      expect(
        recordedCalls.last.headers?['X-API-Key'],
        'super-secret-main-key',
      );
      expect(engine.serverEpochId, 'epoch_reseeded');
      expect(pushRes['backupSnapshotId'], 'snap_pre_reseed_1');

      // Persists to local disk snapshot, but NEVER appears in exported sync bundle or backup JSON
      engine.saveToDisk();
      final reloaded = FlutterLedgerEngine(storageFilePath: statePath);
      expect(reloaded.serverApiKey, 'super-secret-main-key');

      final bundle = engine.exportFullSyncBundle();
      expect(bundle.containsKey('serverApiKey'), isFalse);
      final backupJson = engine.exportBackupJson();
      expect(backupJson.contains('super-secret-main-key'), isFalse);
    });

    test(
        'handles 409 SERVER_EPOCH_MISMATCH, 401, 403 (MCP & generic), and 429 (rate limit & auth lockout)',
        () async {
      final today = getLocalTodayDateStr();
      SyncHttpException? nextError;
      var serverEpoch = 'epoch_v1';

      final engine = FlutterLedgerEngine(
        serverApiKey: 'key-1',
        httpPost: (
          Uri uri,
          Map<String, dynamic> body, {
          Map<String, String>? headers,
        }) async {
          if (nextError != null) {
            final err = nextError!;
            nextError = null;
            throw err;
          }
          return <String, dynamic>{
            'serverEpochId': serverEpoch,
            'appliedCount': (body['ops'] as List<dynamic>? ?? <dynamic>[]).length,
            'serverOps': <dynamic>[],
            'conflicts': <dynamic>[],
          };
        },
      );

      engine.recordManualTransaction(
        amount: '20.00',
        merchantOrNote: '保留的本地流水',
        txDate: today,
      );
      expect((await engine.syncWithServer())['success'], isTrue);
      expect(engine.serverEpochId, 'epoch_v1');

      // 401
      nextError = const SyncHttpException(
        statusCode: 401,
        errorCode: 'Unauthorized: missing or invalid API key',
        message: 'Unauthorized: missing or invalid API key',
      );
      final res401 = await engine.syncWithServer();
      expect(res401['success'], isFalse);
      expect(res401['statusCode'], 401);
      expect(res401['message'], contains('401'));
      expect(res401['message'], contains('API Key'));

      // 403 MCP key
      nextError = const SyncHttpException(
        statusCode: 403,
        errorCode: 'Forbidden: MCP API key is scoped to /mcp only',
        message: 'Forbidden: MCP API key is scoped to /mcp only',
      );
      final res403Mcp = await engine.syncWithServer();
      expect(res403Mcp['success'], isFalse);
      expect(res403Mcp['message'], contains('MCP'));
      expect(res403Mcp['message'], contains('403'));

      // 403 generic
      nextError = const SyncHttpException(
        statusCode: 403,
        errorCode: 'Forbidden',
        message: 'Forbidden',
      );
      final res403 = await engine.syncWithServer();
      expect(res403['success'], isFalse);
      expect(res403['message'], contains('权限不足 (403)'));

      // 429 general rate limit
      nextError = const SyncHttpException(
        statusCode: 429,
        errorCode: 'Too Many Requests',
        message: 'Too Many Requests',
        retryAfterSeconds: 42,
      );
      final res429 = await engine.syncWithServer();
      expect(res429['success'], isFalse);
      expect(res429['message'], contains('429'));
      expect(res429['message'], contains('42 秒'));

      // 429 auth lockout
      nextError = const SyncHttpException(
        statusCode: 429,
        errorCode: 'Too many failed authentication attempts; temporarily blocked',
        message: 'Too many failed authentication attempts; temporarily blocked',
        retryAfterSeconds: 900,
      );
      final res429Auth = await engine.syncWithServer();
      expect(res429Auth['success'], isFalse);
      expect(res429Auth['message'], contains('鉴权失败次数过多'));
      expect(res429Auth['message'], contains('900 秒'));

      // 409 SERVER_EPOCH_MISMATCH triggers reset protection without mutating local data
      serverEpoch = 'epoch_v2_reset';
      nextError = const SyncHttpException(
        statusCode: 409,
        errorCode: 'SERVER_EPOCH_MISMATCH',
        message: 'Server epoch has changed; resolve reset before syncing ops',
        responseBody: <String, dynamic>{
          'error': 'SERVER_EPOCH_MISMATCH',
          'serverEpochId': 'epoch_v2_reset',
          'serverResetDetected': true,
        },
      );
      final res409 = await engine.syncWithServer();
      expect(res409['success'], isFalse);
      expect(res409['statusCode'], 409);
      expect(res409['serverResetDetected'], isTrue);
      expect(res409['remoteServerEpochId'], 'epoch_v2_reset');
      expect(engine.serverResetDetected, isTrue);
      expect(engine.lastSyncError, isNull);
      expect(engine.transactions.length, 1);

      // pullFromServerReset and pushLocalBundleToServer store formatted lastSyncError on 401
      nextError = const SyncHttpException(
        statusCode: 401,
        message: 'Unauthorized',
      );
      await expectLater(
        engine.pullFromServerReset(),
        throwsA(isA<SyncHttpException>()),
      );
      expect(engine.lastSyncError, contains('401'));

      nextError = const SyncHttpException(
        statusCode: 403,
        message: 'MCP API key is scoped to /mcp only',
      );
      await expectLater(
        engine.pushLocalBundleToServer(),
        throwsA(isA<SyncHttpException>()),
      );
      expect(engine.lastSyncError, contains('MCP'));
    });

    test(
        'real loopback HttpServer verifies wire-level X-API-Key header and 401/403/409/429 parsing',
        () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? lastSeenApiKey;
      String? lastSeenNodeId;
      String? lastExpectedEpoch;
      var serverEpoch = 'epoch_live_1';

      server.listen((HttpRequest req) async {
        lastSeenApiKey = req.headers.value('x-api-key');
        lastSeenNodeId = req.headers.value('x-node-id');
        final rawBody = await utf8.decoder.bind(req).join();
        final decoded = rawBody.isNotEmpty
            ? jsonDecode(rawBody) as Map<String, dynamic>
            : <String, dynamic>{};
        lastExpectedEpoch = decoded['expectedServerEpochId'] as String?;

        req.response.headers.contentType = ContentType.json;
        if (lastSeenApiKey == 'mcp-only-key') {
          req.response.statusCode = 403;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'error': 'Forbidden: MCP API key is scoped to /mcp only',
            }),
          );
        } else if (lastSeenApiKey == 'rate-limit-key') {
          req.response.statusCode = 429;
          req.response.headers.set(HttpHeaders.retryAfterHeader, '17');
          req.response.write(
            jsonEncode(<String, dynamic>{
              'error': 'Too Many Requests',
              'retryAfterSeconds': 17,
            }),
          );
        } else if (lastSeenApiKey != 'main-admin-key') {
          req.response.statusCode = 401;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'error': 'Unauthorized: missing or invalid API key',
            }),
          );
        } else if (lastExpectedEpoch != null &&
            lastExpectedEpoch != serverEpoch) {
          req.response.statusCode = 409;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'error': 'SERVER_EPOCH_MISMATCH',
              'message':
                  'Server epoch has changed; resolve reset before syncing ops',
              'serverEpochId': serverEpoch,
              'serverResetDetected': true,
            }),
          );
        } else {
          req.response.statusCode = 200;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'serverEpochId': serverEpoch,
              'appliedCount': (decoded['ops'] as List<dynamic>? ?? <dynamic>[]).length,
              'serverOps': <dynamic>[],
              'conflicts': <dynamic>[],
            }),
          );
        }
        await req.response.close();
      });

      final engine = FlutterLedgerEngine(
        serverUrl: 'http://127.0.0.1:${server.port}',
        serverApiKey: 'wrong-key',
      );

      final r401 = await engine.syncWithServer();
      expect(r401['statusCode'], 401);
      expect(lastSeenApiKey, 'wrong-key');
      expect(lastSeenNodeId, engine.hlc.nodeId);

      final r403 = await engine.syncWithServer(apiKey: 'mcp-only-key');
      expect(r403['statusCode'], 403);
      expect(r403['message'], contains('MCP'));

      final r429 = await engine.syncWithServer(apiKey: 'rate-limit-key');
      expect(r429['statusCode'], 429);
      expect(r429['message'], contains('17 秒'));

      final r200 = await engine.syncWithServer(apiKey: 'main-admin-key');
      expect(r200['success'], isTrue);
      expect(engine.serverEpochId, 'epoch_live_1');

      serverEpoch = 'epoch_live_2';
      final r409 = await engine.syncWithServer();
      expect(lastExpectedEpoch, 'epoch_live_1');
      expect(r409['statusCode'], 409);
      expect(r409['serverResetDetected'], isTrue);
      expect(engine.serverResetDetected, isTrue);
    });

    testWidgets(
        'SettingsPage CloudSyncSection shows 3456 hint, obscured API Key field with toggle, and localized 401/403/409/429 feedback',
        (WidgetTester tester) async {
      await setPhoneViewport(tester);
      SyncHttpException? nextError;
      String? capturedKey;

      final engine = FlutterLedgerEngine(
        httpPost: (
          Uri uri,
          Map<String, dynamic> body, {
          Map<String, String>? headers,
        }) async {
          capturedKey = headers?['X-API-Key'];
          if (nextError != null) {
            final err = nextError!;
            nextError = null;
            throw err;
          }
          return <String, dynamic>{
            'serverEpochId': 'epoch_ui_1',
            'appliedCount': 0,
            'serverOps': <dynamic>[],
            'conflicts': <dynamic>[],
          };
        },
      );

      await tester.pumpWidget(GeekLedgerApp(engine: engine));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();

      // Verify URL field defaults to port 3456
      final urlFieldFinder = find.widgetWithText(TextField, '同步服务端地址 (URL)');
      await tester.ensureVisible(urlFieldFinder);
      final urlField = tester.widget<TextField>(urlFieldFinder);
      expect(urlField.controller?.text, 'http://127.0.0.1:3456');
      expect(urlField.decoration?.hintText, contains('3456'));

      // Verify API Key field is obscured by default and toggleable
      final apiKeyFieldFinder =
          find.widgetWithText(TextField, '服务端 API Key (X-API-Key)');
      await tester.ensureVisible(apiKeyFieldFinder);
      expect(tester.widget<TextField>(apiKeyFieldFinder).obscureText, isTrue);

      await tester.tap(find.byTooltip('显示 API Key'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(apiKeyFieldFinder).obscureText, isFalse);

      await tester.enterText(apiKeyFieldFinder, 'ui-secret-key');
      await tester.pumpAndSettle();
      expect(engine.serverApiKey, 'ui-secret-key');

      final syncBtn = find.text('立即与服务端同步');
      await tester.ensureVisible(syncBtn);

      // Trigger 401
      nextError = const SyncHttpException(
        statusCode: 401,
        message: 'Unauthorized',
      );
      await tester.tap(syncBtn);
      await tester.pumpAndSettle();
      expect(capturedKey, 'ui-secret-key');
      expect(find.textContaining('鉴权失败 (401)'), findsOneWidget);

      // Trigger 403 MCP
      nextError = const SyncHttpException(
        statusCode: 403,
        message: 'Forbidden: MCP API key is scoped to /mcp only',
      );
      await tester.tap(syncBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('MCP 专用 Key'), findsOneWidget);

      // Trigger 429
      nextError = const SyncHttpException(
        statusCode: 429,
        message: 'Too Many Requests',
        retryAfterSeconds: 30,
      );
      await tester.tap(syncBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('触发服务端限流 (429)'), findsOneWidget);

      // Trigger 409 epoch mismatch
      nextError = const SyncHttpException(
        statusCode: 409,
        errorCode: 'SERVER_EPOCH_MISMATCH',
        message: 'Server epoch changed',
        responseBody: <String, dynamic>{
          'error': 'SERVER_EPOCH_MISMATCH',
          'serverEpochId': 'epoch_ui_reset',
          'serverResetDetected': true,
        },
      );
      await tester.tap(syncBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('检测到服务端数据曾重置或恢复'), findsOneWidget);
      expect(find.textContaining('409'), findsOneWidget);
    });
  });
}
