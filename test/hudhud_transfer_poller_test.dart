import 'dart:async';
import 'dart:io';

import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/logic/hudhud_transfer_poller.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

HudhudTransfer _t(String status) => HudhudTransfer(awb: 'HE1', status: status);

class _Harness {
  _Harness(this.async, this.respond, {Duration delay = Duration.zero}) {
    poller = HudhudTransferPoller(
      fetch: () async {
        fetchTimes.add(async.elapsed);
        if (delay > Duration.zero) await Future<void>.delayed(delay);
        return respond(fetchTimes.length);
      },
      onUpdate: (t) => updates.add(t?.status ?? 'null'),
      onError: (_) => errors++,
    );
  }

  final FakeAsync async;
  final HudhudTransfer? Function(int call) respond;
  late final HudhudTransferPoller poller;
  final fetchTimes = <Duration>[];
  final updates = <String>[];
  var errors = 0;
}

void main() {
  test('polls every 30 s, first poll after one interval', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _t('REQUESTED'));
      h.poller.start();
      async.elapse(const Duration(seconds: 29));
      expect(h.fetchTimes, isEmpty);
      async.elapse(const Duration(seconds: 62));
      expect(h.fetchTimes, [
        const Duration(seconds: 30),
        const Duration(seconds: 60),
        const Duration(seconds: 90),
      ]);
      expect(h.updates, ['REQUESTED', 'REQUESTED', 'REQUESTED']);
      h.poller.stop();
    });
  });

  test('start(immediately: true) polls at once', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _t('REQUESTED'));
      h.poller.start(immediately: true);
      async.flushMicrotasks();
      expect(h.fetchTimes, [Duration.zero]);
      h.poller.stop();
    });
  });

  test('stops by itself once the transfer leaves a polled state', () {
    fakeAsync((async) {
      final h = _Harness(
        async,
        (call) => _t(call < 3 ? 'HUDHUD_DELIVERY' : 'DELIVERED'),
      );
      h.poller.start();
      async.elapse(const Duration(minutes: 5));
      expect(h.fetchTimes, hasLength(3));
      expect(h.updates.last, 'DELIVERED');
      expect(h.poller.isRunning, isFalse);
    });
  });

  test('never overlaps requests: next poll waits for the slow response', () {
    fakeAsync((async) {
      final h = _Harness(
        async,
        (_) => _t('REQUESTED'),
        delay: const Duration(seconds: 20),
      );
      h.poller.start();
      async.elapse(const Duration(seconds: 100));
      // 30 → reply at 50 → 80 → reply at 100.
      expect(h.fetchTimes, [
        const Duration(seconds: 30),
        const Duration(seconds: 80),
      ]);
      h.poller.stop();
    });
  });

  test('transient errors keep polling; others stop with onError', () {
    fakeAsync((async) {
      final h = _Harness(async, (call) {
        if (call == 1) throw const SocketException('offline');
        if (call == 2) throw const ApiException(503, 'busy');
        if (call == 3) throw TimeoutException('slow');
        throw const ApiException(403, 'denied');
      });
      h.poller.start();
      async.elapse(const Duration(minutes: 3));
      expect(h.fetchTimes, hasLength(4));
      expect(h.errors, 1);
      expect(h.poller.isRunning, isFalse);
    });
  });

  test('pause holds polling; resume polls at once', () {
    fakeAsync((async) {
      final h = _Harness(async, (_) => _t('REQUESTED'));
      h.poller.start();
      async.elapse(const Duration(seconds: 10));
      h.poller.pause();
      async.elapse(const Duration(minutes: 2));
      expect(h.fetchTimes, isEmpty);
      h.poller.resume();
      async.flushMicrotasks();
      expect(h.fetchTimes, [const Duration(seconds: 130)]);
      async.elapse(const Duration(seconds: 30));
      expect(h.fetchTimes, hasLength(2));
      h.poller.stop();
    });
  });

  test('stop discards a response still in flight', () {
    fakeAsync((async) {
      final h = _Harness(
        async,
        (_) => _t('REQUESTED'),
        delay: const Duration(seconds: 5),
      );
      h.poller.start(immediately: true);
      async.elapse(const Duration(seconds: 1));
      h.poller.stop();
      async.elapse(const Duration(minutes: 2));
      expect(h.updates, isEmpty);
      expect(h.fetchTimes, hasLength(1));
    });
  });
}
