import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/add_shipment/presentation/screens/print_shipment_screen.dart';
import 'package:courier_app/features/payment/data/payment_status_api.dart';
import 'package:courier_app/features/payment/payment_status_poller.dart';

import 'pesapal_api.dart';

enum _Phase { initiating, initiateFailed, paying, failed, stalled }

/// Pesapal hosted checkout (spec section 7): initiate once, open the
/// returned `redirectUrl` in an in-app WebView, and poll
/// `GET /payment/status?awb=` alongside until SUCCESS / FAILED / timeout.
class PesapalPaymentScreen extends StatefulWidget {
  const PesapalPaymentScreen({
    super.key,
    required this.awb,
    required this.payerAccount,
    required this.addedBy,
    this.onPaid,
  });

  final String awb;

  /// Normalized `09…` phone, or empty when none was entered.
  final String payerAccount;
  final int addedBy;

  /// Called on SUCCESS. Defaults to replacing this screen with the printout.
  final void Function(BuildContext context)? onPaid;

  @override
  State<PesapalPaymentScreen> createState() => _PesapalPaymentScreenState();
}

class _PesapalPaymentScreenState extends State<PesapalPaymentScreen>
    with WidgetsBindingObserver {
  final _api = PesapalApi();
  final _statusApi = PaymentStatusApi();
  late final PaymentStatusPoller _poller;

  _Phase _phase = _Phase.initiating;
  String? _message;
  WebViewController? _web;
  int _loadProgress = 0;
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poller = PaymentStatusPoller(
      fetch: () => _statusApi.generalStatus(widget.awb),
      onSuccess: (_) => _onPaid(),
      onFailed: (_) => _set(_Phase.failed,
          'The payment failed. Start a new payment or use another method.'),
      onTimeout: () => _set(_Phase.stalled,
          'No confirmation after 10 minutes. Check again before starting a '
          'new payment — the customer may already have paid.'),
      onUnknown: (s, _) => _set(_Phase.stalled,
          'Unexpected payment status: ${s.isEmpty ? '(empty)' : s}'),
      onError: (e) => _set(_Phase.stalled, _text(e)),
    );
    _initiate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _poller.pause();
      case AppLifecycleState.resumed:
        _poller.resume();
      default:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poller.stop();
    super.dispose();
  }

  Future<void> _initiate() async {
    _poller.stop();
    setState(() {
      _phase = _Phase.initiating;
      _message = null;
      _web = null;
    });
    try {
      final url = await _api.initiate(
        awb: widget.awb,
        payerAccount: widget.payerAccount,
        addedBy: widget.addedBy,
      );
      if (!mounted) return;
      final web = _buildController()..loadRequest(url);
      setState(() {
        _web = web;
        _phase = _Phase.paying;
      });
      _poller.start();
    } catch (e) {
      _set(_Phase.initiateFailed, _text(e));
    }
  }

  WebViewController _buildController() => WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(NavigationDelegate(
      onProgress: (p) {
        if (mounted) setState(() => _loadProgress = p);
      },
      onNavigationRequest: (request) {
        final uri = Uri.tryParse(request.url);
        if (uri == null) return NavigationDecision.prevent;
        if (uri.scheme == 'http' ||
            uri.scheme == 'https' ||
            uri.scheme == 'about' ||
            uri.scheme == 'data') {
          return NavigationDecision.navigate;
        }
        // tel:, mailto:, wallet/bank app links: hand to the OS.
        launchUrl(uri, mode: LaunchMode.externalApplication)
            .catchError((_) => false);
        return NavigationDecision.prevent;
      },
    ));

  void _checkAgain() {
    setState(() {
      _phase = _Phase.paying;
      _message = null;
    });
    _poller.start();
  }

  void _onPaid() {
    if (!mounted) return;
    final onPaid = widget.onPaid;
    if (onPaid != null) {
      // Let PopScope rebuild with canPop = true before the caller pops.
      setState(() => _paid = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onPaid(context);
      });
      return;
    }
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => PrintShipmentScreen(trackingNumber: widget.awb),
      ),
    );
  }

  void _set(_Phase phase, String? message) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _message = message;
    });
  }

  static String _text(Object e) {
    final t = e.toString();
    return t.startsWith('Exception: ') ? t.substring(11) : t;
  }

  Future<bool> _confirmLeave() async {
    if (_phase != _Phase.paying) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave payment?'),
        content: const Text(
            'The app will stop waiting for confirmation. If the customer '
            'completes the payment, it is still recorded on the shipment.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Stay')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Leave')),
        ],
      ),
    );
    return leave ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _paid || _phase != _Phase.paying,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmLeave() && mounted) navigator.pop();
      },
      child: Scaffold(
        backgroundColor: context.palette.background,
        appBar: AppBar(
          title: const Text('Pesapal Payment',
              style: TextStyle(fontWeight: FontWeight.bold)),
          backgroundColor: context.palette.appBarBackground,
          elevation: 0,
          actions: [
            if (_web != null)
              IconButton(
                tooltip: 'Reload page',
                onPressed: () => _web!.reload(),
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        body: Column(
          children: [
            _buildStatusBar(),
            if (_web != null && _loadProgress < 100)
              LinearProgressIndicator(value: _loadProgress / 100),
            Expanded(
              child: _web != null
                  ? WebViewWidget(controller: _web!)
                  : _phase == _Phase.initiating
                      ? const Center(child: CircularProgressIndicator())
                      : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBar() {
    final (Color color, String text) = switch (_phase) {
      _Phase.initiating => (BrandColors.orange, 'Starting Pesapal checkout...'),
      _Phase.paying => (
          BrandColors.orange,
          'AWB ${widget.awb} · Waiting for payment confirmation...'
        ),
      _Phase.initiateFailed ||
      _Phase.failed =>
        (BrandColors.danger, _message ?? 'Payment failed'),
      _Phase.stalled => (BrandColors.info, _message ?? 'Status unclear'),
    };
    final waiting = _phase == _Phase.initiating || _phase == _Phase.paying;
    final retry = _phase == _Phase.initiateFailed || _phase == _Phase.failed;

    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          if (waiting) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
          ),
          if (retry || _phase == _Phase.stalled)
            TextButton(
              onPressed: retry ? _initiate : _checkAgain,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: Text(retry ? 'Start new payment' : 'Check again'),
            ),
        ],
      ),
    );
  }
}
