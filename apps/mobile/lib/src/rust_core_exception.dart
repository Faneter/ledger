/// Error thrown when the Rust Core Engine returns `ok: false` or FFI fails.
class RustCoreException implements Exception {
  RustCoreException(this.message, [this.op]);

  final String message;
  final String? op;

  @override
  String toString() => op != null
      ? 'RustCoreException($op): $message'
      : 'RustCoreException: $message';
}
