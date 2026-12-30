import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'sync_http_exception.dart';

bool fileExistsSync(String path) => File(path).existsSync();

String? readFileAsStringSync(String path) {
  final file = File(path);
  if (!file.existsSync()) return null;
  return file.readAsStringSync();
}

void writeAtomicJsonSync(
  String path,
  Map<String, dynamic> snapshot,
  String tmpPath,
) {
  final encoded = jsonEncode(snapshot);
  final file = File(path);
  final dir = file.parent;
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final tmpFile = File(tmpPath);
  tmpFile.writeAsStringSync(encoded, flush: true);
  if (file.existsSync()) {
    try {
      tmpFile.renameSync(file.path);
      return;
    } catch (_) {
      // Fallback on filesystems disallowing overwrite on rename
    }
  }
  file.writeAsStringSync(encoded, flush: true);
  if (tmpFile.existsSync()) {
    try {
      tmpFile.deleteSync();
    } catch (_) {}
  }
}

Future<void> writeAtomicJsonInBackground(
  String path,
  Map<String, dynamic> snapshot,
  String tmpPath,
) =>
    Zone.root.run(
      () => Isolate.run(() => writeAtomicJsonSync(path, snapshot, tmpPath)),
    );

Future<Map<String, dynamic>> defaultJsonHttpPost(
  Uri uri,
  Map<String, dynamic> body, {
  Map<String, String>? headers,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client.postUrl(uri);
    req.headers.contentType = ContentType.json;
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    headers?.forEach((k, v) => req.headers.set(k, v));
    req.write(jsonEncode(body));
    final resp = await req.close().timeout(const Duration(seconds: 15));
    final respBody = await resp.transform(utf8.decoder).join();
    if (resp.statusCode >= 400) {
      Map<String, dynamic>? parsedMap;
      String? errorCode;
      String? serverMessage;
      int? retryAfterSeconds;
      if (respBody.isNotEmpty) {
        try {
          final parsed = jsonDecode(respBody);
          if (parsed is Map) {
            parsedMap = Map<String, dynamic>.from(parsed);
            errorCode = parsedMap['error']?.toString();
            serverMessage = parsedMap['message']?.toString();
            final rawRetry = parsedMap['retryAfterSeconds'];
            if (rawRetry is num) {
              retryAfterSeconds = rawRetry.toInt();
            }
          }
        } catch (_) {}
      }
      retryAfterSeconds ??= int.tryParse(
        resp.headers.value(HttpHeaders.retryAfterHeader) ?? '',
      );
      throw SyncHttpException(
        statusCode: resp.statusCode,
        message: serverMessage ?? errorCode ?? 'HTTP ${resp.statusCode}',
        errorCode: errorCode,
        responseBody: parsedMap,
        retryAfterSeconds: retryAfterSeconds,
        uri: uri,
      );
    }
    if (respBody.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(respBody);
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw const FormatException('同步服务端返回的响应格式无效');
  } finally {
    client.close(force: true);
  }
}
