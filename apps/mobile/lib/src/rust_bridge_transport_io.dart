import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'rust_bindings.g.dart';
import 'rust_core_exception.dart';

/// Native `dart:ffi` transport to the compiled `packages/core-rs` library.
class RustCoreTransport {
  RustCoreTransport._(DynamicLibrary library)
      : _bindings = LedgerCoreRsBindings(library);

  static RustCoreTransport? _shared;

  final LedgerCoreRsBindings _bindings;

  static RustCoreTransport shared() =>
      _shared ??= RustCoreTransport._(_loadDefaultLibrary());

  static RustCoreTransport open(String libraryPath) =>
      RustCoreTransport._(DynamicLibrary.open(libraryPath));

  static DynamicLibrary _loadDefaultLibrary() {
    final envPath = Platform.environment['LEDGER_CORE_RS_LIB'];
    if (envPath != null && envPath.isNotEmpty && File(envPath).existsSync()) {
      return DynamicLibrary.open(envPath);
    }

    if (Platform.isIOS) {
      return DynamicLibrary.process();
    }

    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[];

    if (Platform.isWindows) {
      candidates.addAll(<String>[
        'apps/mobile/native/win64/ledger_core_rs.dll',
        'native/win64/ledger_core_rs.dll',
        'packages/core-rs/target/release/ledger_core_rs.dll',
        '../../packages/core-rs/target/release/ledger_core_rs.dll',
        '$exeDir${Platform.pathSeparator}ledger_core_rs.dll',
        'ledger_core_rs.dll',
      ]);
    } else if (Platform.isAndroid || Platform.isLinux) {
      candidates.addAll(<String>[
        'libledger_core_rs.so',
        'apps/mobile/native/linux/libledger_core_rs.so',
        'packages/core-rs/target/release/libledger_core_rs.so',
        '../../packages/core-rs/target/release/libledger_core_rs.so',
        '$exeDir${Platform.pathSeparator}libledger_core_rs.so',
      ]);
    } else if (Platform.isMacOS) {
      candidates.addAll(<String>[
        'libledger_core_rs.dylib',
        'apps/mobile/native/macos/libledger_core_rs.dylib',
        'packages/core-rs/target/release/libledger_core_rs.dylib',
        '../../packages/core-rs/target/release/libledger_core_rs.dylib',
        '$exeDir${Platform.pathSeparator}libledger_core_rs.dylib',
      ]);
    }

    Object? lastError;
    for (final candidate in candidates) {
      if (candidate.contains(Platform.pathSeparator) ||
          candidate.contains('/')) {
        if (!File(candidate).existsSync()) continue;
      }
      try {
        return DynamicLibrary.open(candidate);
      } catch (e) {
        lastError = e;
        // Continue trying fallback paths.
      }
    }

    throw StateError(
      'Unable to locate ledger_core_rs native library. '
      'Run `pnpm build:core-rs` or set LEDGER_CORE_RS_LIB.'
      '${lastError != null ? ' (last error: $lastError)' : ''}',
    );
  }

  /// Synchronously invokes a Rust Core operation via `ledger_invoke`.
  dynamic invokeRaw(Map<String, dynamic> payload) {
    final op = payload['op'] as String?;
    final reqBytes = utf8.encode(jsonEncode(payload));
    final allocLen = reqBytes.isEmpty ? 1 : reqBytes.length;

    final reqPtr = _bindings.ledger_alloc(allocLen);
    if (reqPtr == nullptr) {
      throw RustCoreException('ledger_alloc failed for request buffer', op);
    }

    // `ledger_alloc` guarantees 8-byte alignment, safe to cast to `Pointer<Uint32>`.
    final outLenPtr = _bindings.ledger_alloc(4).cast<Uint32>();
    if (outLenPtr == nullptr) {
      _bindings.ledger_dealloc(reqPtr, allocLen);
      throw RustCoreException('ledger_alloc failed for outLen pointer', op);
    }

    try {
      if (reqBytes.isNotEmpty) {
        reqPtr.asTypedList(reqBytes.length).setAll(0, reqBytes);
      }
      outLenPtr.value = 0;

      final respPtr = _bindings.ledger_invoke(reqPtr, reqBytes.length, outLenPtr);
      final respLen = outLenPtr.value;
      if (respPtr == nullptr || respLen == 0) {
        throw RustCoreException('ledger_invoke returned empty response', op);
      }

      try {
        final respCopy = Uint8List.fromList(respPtr.asTypedList(respLen));
        final decoded =
            jsonDecode(utf8.decode(respCopy)) as Map<String, dynamic>;
        if (decoded['ok'] != true) {
          final err = (decoded['error'] as String?) ?? 'Unknown Rust core error';
          throw RustCoreException(err, op);
        }
        return decoded['data'];
      } finally {
        _bindings.ledger_dealloc(respPtr, respLen);
      }
    } finally {
      _bindings.ledger_dealloc(reqPtr, allocLen);
      _bindings.ledger_dealloc(outLenPtr.cast<Uint8>(), 4);
    }
  }
}
