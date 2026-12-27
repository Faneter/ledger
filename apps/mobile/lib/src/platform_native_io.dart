import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:jni/jni.dart';

import 'android_native.g.dart';

String? getAndroidStorageFilePathSync() {
  if (!Platform.isAndroid) return null;
  try {
    final path = NativePlatformHelper.storagePath?.toDartString(
      releaseOriginal: true,
    );
    if (path != null && path.trim().isNotEmpty) {
      return path.trim();
    }
  } catch (e, st) {
    debugPrint('MobilePlatformBridge.getStorageFilePathSync failed: $e\n$st');
    return null;
  }
  return null;
}

int? getAndroidMonetSeedColorSync() {
  if (!Platform.isAndroid) return null;
  try {
    final argb = NativePlatformHelper.monetSeedColor;
    return argb == 0 ? null : argb;
  } catch (e, st) {
    debugPrint('MobilePlatformBridge.getMonetSeedColorSync failed: $e\n$st');
    return null;
  }
}
