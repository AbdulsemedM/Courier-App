import 'dart:async';
import 'dart:io';

import 'package:courier_app/features/payment/payment_status_poller.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records poller callbacks and lets each test script the fetch responses.
class _Harness {
  _Harness(this.async, this.respond) {
    final start = DateTime(2026, 1, 1);
    poller = PaymentStatusPoller(
      now: () => start.add(async.elapsed),
      fetch: () async {
        fetchTimes.add(async.elapsed);
        return respond(fetchTimes.length);
      },
      onSuccess: (_) => events.add('success'),
      onFailed: (_) => events.add('failed'),
      onTimeout: () => events.add('timeout'),
      onUnknown: (s, _) => events.add('unknown:$s'),
      onError: (e) => events.add('error'),
    );
  }

  final FakeAsync async;

  /// Given the 1-based call number, returns a response or throws.
  final Object? Function(int call) respond;
  late final PaymentStatusPoller poller;
  final fetchTimes = <Duration>[];
  final events = <String>[];
}

Map<String, Object?> _status(String s) => {'status': 200, 'message': s};

void main() {
  group('extractPaymentStatus', () {
    test('prefers data.paymentStatus, then paymentStatus, then message', () {
      expect(
          PaymentStatusPoller.extractPaymentStatus({
            'data': {'paymentStatus': ' success '},
            'paymentStatus': 'FAILED',
            'message': 'PENDING',
          }),
          'SUCCESS');
      expect(
          PaymentStatusPoller.extractPaymentStatus(
              {'paymentStatus': 'failed', 'message': 'PENDING'}),
          'FAILED');
      expect(PaymentStatusPoller.extractPaymentStatus({'message': 'Pending'}),
          'PENDING');
      expect(PaymentStatusPoller.extractPaymentStatus(null), '');
      expect(PaymentStatusPoller.extractPaymentStatus('SUCCESS'), '');
    });
  });

  group('isTransientError', () {
    test('network failures and 408/425/429/5xx are transient', () {
      for (final code in [408, 425, 429, 500, 502, 503]) {
        expect(PaymentStatusPoller.isTransientError(ApiException(code, '')),
            isTrue,
            reason: '$code');
      }
      expect(PaymentStatusPoller.isTransientError(const SocketException('x')),
          isTrue);
      expect(PaymentStatusPoller.isTransientError(TimeoutException('x')),
          isTrue);
    });

    test('client errors and unexpected exceptions are not', () {
      for (final code in [400, 401, 403, 404, 409, 422]) {
        expect(PaymentStatusPoller.isTransientError(ApiException(code, '')),
            isFalse,
            reason: '$code');
      }
      expect(PaymentStatusPoller.isTransientError(const FormatException()),
          isFalse);
    });
  });

  test('polls immediately, every 2s, and stops on SUCCESS', () {
    fakeAsync((async) {
      final h = _Harness(
          async, (call) => _status(call < 4 ? 'PENDING' : 'SUCCESS'));
      h.poller.start();
      async.elapse(const Duration(seconds: 30));

      expect(h.fetchTimes, const [
        Duration.zero,
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 6),
      ]);
      expect(h.events, ['success']);
      expect(h.poller.isRunning, isFalse);
    });
  });

  test('FAILED is terminal; unknown statuses keep polling', () {
    fakeAsync((async) {
      final failed = _Harness(async, (_) => _status('FAILED'));
      failed.poller.start();
      final unknown =
          _Harness(async, (n) => n < 3 ? {'message': 'Weird'} : _status('PAID'));
      unknown.poller.start();
      async.elapse(const Duration(seconds: 10));

      expect(failed.events, ['failed']);
      expect(failed.fetchTimes, hasLength(1));
      expect(unknown.events, ['unknown:WEIRD', 'unknown:WEIRD', 'success']);
      expect(unknown.fetchTimes, hasLength(3));
    });
  });

  test('in-progress statuses poll without reporting unknown', () {
    fakeAsync((async) {
      final h = _Harness(
          async, (n) => n == 1 ? _status('INITIATED') : _status('CANCELLED'));
      h.poller.start();
      async.elapse(const Duration(seconds: 10));

      expect(h.events, ['failed']);
      expect(h.fetchTimes, hasLength(2));
    });
  });

  test('switches to 5s after 2 minutes and times out at 10 minutes', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _status('PENDING'));
      h.poller.start();
      async.elapse(const Duration(minutes: 11));

      final gaps = [
        for (var i = 1; i < h.fetchTimes.length; i++)
          h.fetchTimes[i] - h.fetchTimes[i - 1]
      ];
      final fast = gaps.where((g) => g == const Duration(seconds: 2)).length;
      final slow = gaps.where((g) => g == const Duration(seconds: 5)).length;
      // 0..120s every 2s = 60 gaps, then 125..595s every 5s = 95 gaps;
      // at 600s the deadline fires without another fetch.
      expect(fast, 60);
      expect(slow, 95);
      expect(fast + slow, gaps.length);
      expect(h.fetchTimes.last, const Duration(minutes: 10) - const Duration(seconds: 5));
      expect(h.events, ['timeout']);
    });
  });

  test('keeps polling through transient errors', () {
    fakeAsync((async) {
      final h = _Harness(async, (call) {
        if (call == 1) throw const SocketException('offline');
        if (call == 2) throw const ApiException(503, 'down');
        if (call == 3) throw const ApiException(429, 'slow down');
        return _status('SUCCESS');
      });
      h.poller.start();
      async.elapse(const Duration(seconds: 30));

      expect(h.fetchTimes, hasLength(4));
      expect(h.events, ['success']);
    });
  });

  test('stops with onError on a non-transient error', () {
    fakeAsync((async) {
      final h = _Harness(async, (call) {
        if (call == 1) return _status('PENDING');
        throw const ApiException(404, 'not found');
      });
      h.poller.start();
      async.elapse(const Duration(seconds: 30));

      expect(h.fetchTimes, hasLength(2));
      expect(h.events, ['error']);
      expect(h.poller.isRunning, isFalse);
    });
  });

  test('pause stops polling; resume polls at once; paused time counts', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _status('PENDING'));
      h.poller.start();
      async.elapse(const Duration(seconds: 3)); // polls at 0s, 2s
      h.poller.pause();
      async.elapse(const Duration(minutes: 3));
      expect(h.fetchTimes, hasLength(2));

      h.poller.resume();
      async.flushMicrotasks();
      expect(h.fetchTimes.last, const Duration(minutes: 3, seconds: 3));

      // Past 2 minutes of total elapsed time, so the slow interval applies.
      async.elapse(const Duration(seconds: 5));
      expect(h.fetchTimes.last, const Duration(minutes: 3, seconds: 8));
    });
  });

  test('resuming after the deadline times out without fetching', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _status('PENDING'));
      h.poller.start();
      async.flushMicrotasks();
      h.poller.pause();
      async.elapse(const Duration(minutes: 15));
      h.poller.resume();
      async.flushMicrotasks();

      expect(h.fetchTimes, hasLength(1));
      expect(h.events, ['timeout']);
    });
  });

  test('a response arriving after stop() is ignored', () {
    fakeAsync((async) {
      final completer = Completer<Object?>();
      final events = <String>[];
      final poller = PaymentStatusPoller(
        fetch: () => completer.future,
        onSuccess: (_) => events.add('success'),
        onFailed: (_) => events.add('failed'),
        onTimeout: () => events.add('timeout'),
        onUnknown: (s, _) => events.add('unknown'),
        onError: (_) => events.add('error'),
      );
      poller.start();
      poller.stop();
      completer.complete(_status('SUCCESS'));
      async.flushMicrotasks();

      expect(events, isEmpty);
    });
  });
}
