/// Structured HTTP error thrown by the ledger sync transport layer.
class SyncHttpException implements Exception {
  const SyncHttpException({
    required this.statusCode,
    required this.message,
    this.errorCode,
    this.responseBody,
    this.retryAfterSeconds,
    this.uri,
  });

  final int statusCode;
  final String message;
  final String? errorCode;
  final Map<String, dynamic>? responseBody;
  final int? retryAfterSeconds;
  final Uri? uri;

  @override
  String toString() => 'SyncHttpException($statusCode): $message';
}
