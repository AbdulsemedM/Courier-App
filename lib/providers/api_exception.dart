/// Thrown by [ErrorInterceptor] for HTTP responses with status >= 400.
///
/// Carries the HTTP [statusCode] so callers (e.g. the payment status poller)
/// can tell transient failures (408/425/429/5xx) from client errors.
///
/// [toString] keeps the `Exception: <message>` shape that a plain
/// `Exception(message)` produced, so existing callers that strip the
/// `Exception: ` prefix keep working unchanged.
class ApiException implements Exception {
  final int statusCode;
  final String message;

  const ApiException(this.statusCode, this.message);

  @override
  String toString() => 'Exception: $message';
}
