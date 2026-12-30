part of '../ledger_engine.dart';

Future<Map<String, dynamic>> _defaultJsonHttpPost(
  Uri uri,
  Map<String, dynamic> body, {
  Map<String, String>? headers,
}) =>
    platform_io.defaultJsonHttpPost(uri, body, headers: headers);

math.Random _createSecureRandom() {
  try {
    return math.Random.secure();
  } catch (_) {
    return math.Random();
  }
}

final math.Random _secureRandom = _createSecureRandom();

String _randomHex(int bytes) {
  final sb = StringBuffer();
  for (var i = 0; i < bytes; i++) {
    sb.write(_secureRandom.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// Recursively deep-copies JSON-compatible maps and lists without serialization overhead.
dynamic _deepClone(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key.toString(): _deepClone(entry.value),
    };
  }
  if (value is List) {
    return value.map(_deepClone).toList(growable: true);
  }
  return value;
}

Map<String, dynamic> _cloneMap(Map<String, dynamic> map) =>
    <String, dynamic>{
      for (final entry in map.entries) entry.key: _deepClone(entry.value),
    };

List<Map<String, dynamic>> _cloneListOfMaps(
  List<Map<String, dynamic>> list,
) =>
    list.map(_cloneMap).toList();

bool _asBool(dynamic v, {bool fallback = false}) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == '1' || v.toLowerCase() == 'true';
  return fallback;
}

int _asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) {
    final trimmed = v.trim();
    final i = int.tryParse(trimmed);
    if (i != null) return i;
    final d = double.tryParse(trimmed);
    if (d != null) return d.toInt();
  }
  return fallback;
}

String _asStr(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return v.toString();
}

String? _asNullableStr(dynamic v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

/// Exact integer-cents fixed-point helpers (zero binary floating point).
class _FixedMath {
  static final RegExp _canonicalCnyPattern = RegExp(r'^-?\d+(?:\.\d{1,2})?$');

  static BigInt toCents(RustCoreBridge bridge, Object value) {
    if (value is String) {
      final trimmed = value.trim();
      if (_canonicalCnyPattern.hasMatch(trimmed)) {
        final neg = trimmed.startsWith('-');
        final body = neg ? trimmed.substring(1) : trimmed;
        final dotIdx = body.indexOf('.');
        final BigInt cents;
        if (dotIdx == -1) {
          cents = BigInt.parse(body) * BigInt.from(100);
        } else {
          final intPart = body.substring(0, dotIdx);
          final fracPart = body.substring(dotIdx + 1);
          final fracPadded = fracPart.length == 1 ? '${fracPart}0' : fracPart;
          cents = BigInt.parse('$intPart$fracPadded');
        }
        return neg ? -cents : cents;
      }
    }
    final formatted = bridge.formatCny(value);
    return BigInt.parse(formatted.replaceAll('.', ''));
  }

  static String fromCents(BigInt cents) {
    final neg = cents.isNegative;
    final absVal = cents.abs();
    final major = absVal ~/ BigInt.from(100);
    final minor = (absVal % BigInt.from(100)).toString().padLeft(2, '0');
    return '${neg ? '-' : ''}$major.$minor';
  }

  static BigInt divRoundHalfUp(BigInt numerator, BigInt denominator) {
    if (denominator == BigInt.zero) {
      throw ArgumentError('Division by zero');
    }
    final isNeg = (numerator < BigInt.zero) != (denominator < BigInt.zero);
    final a = numerator.abs();
    final b = denominator.abs();
    final q = a ~/ b;
    final r = a % b;
    final roundedAbs = (r * BigInt.two >= b) ? q + BigInt.one : q;
    return isNeg ? -roundedAbs : roundedAbs;
  }

  static BigInt mulDivCentsRoundHalfUp(
    BigInt value,
    BigInt numerator,
    BigInt denominator,
  ) =>
      divRoundHalfUp(value * numerator, denominator);

  /// Parses an arbitrary non-exponential decimal string into `(scaledInt, scale)`.
  static ({BigInt coeff, int scale}) _parseDecimalParts(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return (coeff: BigInt.zero, scale: 0);
    }
    final neg = trimmed.startsWith('-');
    final body =
        (neg || trimmed.startsWith('+')) ? trimmed.substring(1) : trimmed;
    final dotIdx = body.indexOf('.');
    if (dotIdx == -1) {
      final v = BigInt.parse(body.isEmpty ? '0' : body);
      return (coeff: neg ? -v : v, scale: 0);
    }
    final intPart = body.substring(0, dotIdx);
    final fracPart = body.substring(dotIdx + 1);
    final combined = '${intPart.isEmpty ? '0' : intPart}$fracPart';
    final v = BigInt.parse(combined);
    return (coeff: neg ? -v : v, scale: fracPart.length);
  }

  /// Multiplies two arbitrary decimal strings and rounds HALF_UP to 2 decimals.
  static String mulToCny(RustCoreBridge bridge, String a, String b) {
    final pa = _parseDecimalParts(a);
    final pb = _parseDecimalParts(b);
    final prod = pa.coeff * pb.coeff;
    final totalScale = pa.scale + pb.scale;
    if (totalScale <= 2) {
      final factor = BigInt.from(10).pow(2 - totalScale);
      return bridge.formatCny(fromCents(prod * factor));
    }
    final divisor = BigInt.from(10).pow(totalScale - 2);
    final cents = divRoundHalfUp(prod, divisor);
    return bridge.formatCny(fromCents(cents));
  }
}
