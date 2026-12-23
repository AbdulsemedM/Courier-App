import 'dart:async';

import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:courier_app/features/payment/payment_status_poller.dart';

/// Fetches the latest transfer (`POST /transfers/{awb}/refresh`).
typedef TransferFetcher = Future<HudhudTransfer?> Function();

/// Refreshes a transfer every [interval] while it is waiting for a rider or
/// being delivered (doc, "Polling Strategy"), and stops on its own once the
/// transfer leaves those states.
///
/// * Requests never overlap: the next poll is scheduled after the previous
///   response arrives.
/// * Transient errors (network, 408/425/429/5xx) are skipped silently; other
///   errors go to [onError] and stop polling.
/// * Call [pause]/[resume] from app-lifecycle changes; [resume] polls at once.
class HudhudTransferPoller {
  HudhudTransferPoller({
    required TransferFetcher fetch,
    required this.onUpdate,
    this.onError,
    this.interval = const Duration(seconds: 30),
  }) : _fetch = fetch;

  final TransferFetcher _fetch;
  final void Function(HudhudTransfer? transfer) onUpdate;
  final void Function(Object error)? onError;
  final Duration interval;

  Timer? _timer;
  bool _running = false;
  bool _paused = false;
  bool _inFlight = false;
  int _generation = 0;

  bool get isRunning => _running;
  bool get isPaused => _paused;

  /// Starts polling. The first request goes out after [interval], since the
  /// caller already has fresh data; pass `immediately: true` to poll now.
  void start({bool immediately = false}) {
    stop();
    _running = true;
    if (immediately) {
      _poll();
    } else {
      _scheduleNext();
    }
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _running = false;
    _paused = false;
    _inFlight = false;
  }

  void pause() {
    if (!_running || _paused) return;
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (!_running || !_paused) return;
    _paused = false;
    if (!_inFlight) _poll();
  }

  Future<void> _poll() async {
    if (!_running || _paused) return;
    final generation = _generation;
    _inFlight = true;
    HudhudTransfer? transfer;
    try {
      transfer = await _fetch();
    } catch (error) {
      if (generation != _generation) return;
      _inFlight = false;
      if (PaymentStatusPoller.isTransientError(error)) {
        _scheduleNext();
      } else {
        stop();
        onError?.call(error);
      }
      return;
    }
    if (generation != _generation) return;
    _inFlight = false;

    final keepGoing = shouldPoll(stepFor(transfer));
    if (!keepGoing) stop();
    onUpdate(transfer);
    if (keepGoing) _scheduleNext();
  }

  void _scheduleNext() {
    if (!_running || _paused) return;
    _timer?.cancel();
    _timer = Timer(interval, _poll);
  }
}
