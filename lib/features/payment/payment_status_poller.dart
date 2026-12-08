import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:courier_app/providers/api_exception.dart';

/// Fetches one payment-status response (already JSON-decoded).
typedef PaymentStatusFetcher = Future<Object?> Function();

/// Timing for [PaymentStatusPoller]. Defaults match the web dashboard's
/// `use-payment-flow.js` (spec section 11).
class PaymentPollConfig {
  /// Interval for the first [slowAfter]. The backend throttles provider
  /// reconciliation to one request per 2s per AWB.
  final Duration initialInterval;

  /// Elapsed time after which polling switches to [slowInterval].
  final Duration slowAfter;
  final Duration slowInterval;

  /// Hard deadline measured from [PaymentStatusPoller.start]. Time spent
  /// paused (app in background) counts toward it.
  final Duration timeout;

  const PaymentPollConfig({
    this.initialInterval = const Duration(seconds: 2),
    this.slowAfter = const Duration(minutes: 2),
    this.slowInterval = const Duration(seconds: 5),
    this.timeout = const Duration(minutes: 10),
  });
}

/// Polls a payment-status endpoint until it reports a terminal state.
///
/// Shared by `GET /payment/status?awb=` (eBirr, Pesapal, wallets) and
/// `GET /payment/qpay/status/{awb}` (QPay): pass the matching [fetch].
///
/// * [successStatuses] → [onSuccess], [failedStatuses] → [onFailed]; both
///   stop polling. Any other status (`PENDING`, `INITIATED`, `PROCESSING`,
///   unexpected or empty) keeps polling until the timeout, as the original
///   waiting screen did; unexpected ones are also reported to [onUnknown].
/// * Network errors and HTTP 408/425/429/5xx are transient: keep polling.
///   Other errors (400/401/403/404/409/422, bad JSON …) stop with [onError].
/// * Requests never overlap: the next poll is scheduled only after the
///   previous response arrives.
/// * Call [pause]/[resume] from app-lifecycle changes. Resuming polls
///   immediately; the timeout keeps counting while paused.
class PaymentStatusPoller {
  PaymentStatusPoller({
    required PaymentStatusFetcher fetch,
    required this.onSuccess,
    required this.onFailed,
    required this.onTimeout,
    this.onUnknown,
    required this.onError,
    this.onPending,
    this.config = const PaymentPollConfig(),
    DateTime Function()? now,
  })  : _fetch = fetch,
        _now = now ?? DateTime.now;

  final PaymentStatusFetcher _fetch;
  final DateTime Function() _now;
  final PaymentPollConfig config;

  final void Function(Object? response) onSuccess;
  final void Function(Object? response) onFailed;
  final void Function() onTimeout;

  /// Informational: a status that is neither terminal nor a known
  /// in-progress one (normalized, possibly empty). Polling continues.
  final void Function(String status, Object? response)? onUnknown;

  static const successStatuses = {'SUCCESS', 'PAID'};
  static const failedStatuses = {
    'FAILED', 'FAILURE', 'CANCELLED', 'CANCELED', 'EXPIRED', 'REJECTED',
    'DECLINED',
  };
  static const pendingStatuses = {
    'PENDING', 'INITIATED', 'PROCESSING', 'IN_PROGRESS',
  };
  final void Function(Object error) onError;

  /// Called after every `PENDING` response with the elapsed polling time.
  final void Function(Duration elapsed)? onPending;

  DateTime? _startedAt;
  Timer? _timer;
  bool _running = false;
  bool _paused = false;
  bool _inFlight = false;

  /// Bumped by [start]/[stop] so responses from an earlier run are ignored.
  int _generation = 0;

  bool get isRunning => _running;
  bool get isPaused => _paused;

  Duration get elapsed {
    final started = _startedAt;
    return started == null ? Duration.zero : _now().difference(started);
  }

  /// Starts (or restarts) polling with a fresh deadline. Polls immediately.
  void start() {
    stop();
    _running = true;
    _paused = false;
    _startedAt = _now();
    _poll();
  }

  /// Stops polling. Any response still in flight is discarded.
  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _running = false;
    _paused = false;
    _inFlight = false;
  }

  /// Suspends polling (e.g. app backgrounded). The deadline keeps running.
  void pause() {
    if (!_running || _paused) return;
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  /// Resumes after [pause]: times out at once if the deadline passed while
  /// paused, otherwise polls immediately.
  void resume() {
    if (!_running || !_paused) return;
    _paused = false;
    // A request in flight when we paused will schedule the next poll itself.
    if (!_inFlight) _poll();
  }

  Future<void> _poll() async {
    if (!_running || _paused) return;
    if (elapsed >= config.timeout) {
      stop();
      onTimeout();
      return;
    }

    final generation = _generation;
    _inFlight = true;
    Object? response;
    try {
      response = await _fetch();
    } catch (error) {
      if (generation != _generation) return;
      _inFlight = false;
      if (isTransientError(error)) {
        _scheduleNext();
      } else {
        stop();
        onError(error);
      }
      return;
    }
    if (generation != _generation) return;
    _inFlight = false;

    final status = extractPaymentStatus(response);
    if (successStatuses.contains(status)) {
      stop();
      onSuccess(response);
      return;
    }
    if (failedStatuses.contains(status)) {
      stop();
      onFailed(response);
      return;
    }
    if (!pendingStatuses.contains(status)) onUnknown?.call(status, response);
    if (!_running) return; // A callback may have stopped the poller.
    onPending?.call(elapsed);
    _scheduleNext();
  }

  void _scheduleNext() {
    if (!_running || _paused) return;
    final spent = elapsed;
    final interval =
        spent >= config.slowAfter ? config.slowInterval : config.initialInterval;
    // Wake up no later than the deadline so a timeout is reported on time.
    final remaining = config.timeout - spent;
    final delay = remaining < interval ? remaining : interval;
    _timer = Timer(delay.isNegative ? Duration.zero : delay, _poll);
  }

  /// Status from `data.paymentStatus` → `paymentStatus` → `message`,
  /// trimmed and upper-cased; empty string when none is present.
  static String extractPaymentStatus(Object? response) {
    Object? raw;
    if (response is Map) {
      final data = response['data'];
      if (data is Map) raw = data['paymentStatus'];
      raw ??= response['paymentStatus'];
      raw ??= response['message'];
    }
    return (raw ?? '').toString().trim().toUpperCase();
  }

  /// Network failures (no HTTP status) and HTTP 408/425/429/5xx.
  static bool isTransientError(Object error) {
    if (error is ApiException) {
      final code = error.statusCode;
      return code == 408 || code == 425 || code == 429 || code >= 500;
    }
    return error is SocketException ||
        error is TimeoutException ||
        error is HttpException ||
        error is HandshakeException ||
        error is http.ClientException;
  }
}
