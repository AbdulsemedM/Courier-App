import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/payment/data/payment_initiate_api.dart';
import 'package:courier_app/features/payment/data/payment_status_api.dart';
import 'package:courier_app/features/payment/payment_status_poller.dart';
import '../../bloc/add_shipment_bloc.dart';
import '../../model/payment_invoice_model.dart';
import '../../model/branch_model.dart';
import 'print_shipment_screen.dart';

class PaymentWaitingScreen extends StatefulWidget {
  final String trackingNumber;
  final List<BranchModel> branches;
  final String paymentMethod;
  final String payerAccount;
  final int addedBy;

  /// Called on SUCCESS. Defaults to replacing this screen with the printout.
  final void Function(BuildContext context)? onPaid;

  const PaymentWaitingScreen({
    super.key,
    required this.trackingNumber,
    this.branches = const [],
    required this.paymentMethod,
    required this.payerAccount,
    required this.addedBy,
    this.onPaid,
  });

  @override
  State<PaymentWaitingScreen> createState() => _PaymentWaitingScreenState();
}

enum _PayPhase {
  initiating,
  initiateFailed,
  polling,
  success,
  failed,
  timedOut,
  unknown,
  error,
}

class _PaymentWaitingScreenState extends State<PaymentWaitingScreen>
    with WidgetsBindingObserver {
  final _statusApi = PaymentStatusApi();
  final _initiateApi = PaymentInitiateApi();
  late final PaymentStatusPoller _poller;

  PaymentInvoiceModel? _shipmentDetails;
  _PayPhase _phase = _PayPhase.initiating;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poller = PaymentStatusPoller(
      fetch: () => _statusApi.generalStatus(widget.trackingNumber),
      onSuccess: (_) => _onPaid(),
      onFailed: (_) => _setPhase(_PayPhase.failed,
          'The payment did not go through. Retry, or collect it another way.'),
      onTimeout: () => _setPhase(_PayPhase.timedOut,
          'No confirmation after 10 minutes. Check again before retrying — '
          'the customer may already have paid.'),
      onUnknown: (status, _) => _setPhase(_PayPhase.unknown,
          'Unexpected payment status: ${status.isEmpty ? '(empty)' : status}'),
      onError: (e) => _setPhase(_PayPhase.error, _errorText(e)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fetchShipmentDetails();
      _initiatePayment();
    });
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
    _poller.stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _initiatePayment() async {
    _setPhase(_PayPhase.initiating, null);
    try {
      await _initiateApi.initiate(
        awb: widget.trackingNumber,
        paymentMethod: widget.paymentMethod,
        payerAccount: widget.payerAccount,
        addedBy: widget.addedBy,
      );
      if (!mounted) return;
      _setPhase(_PayPhase.polling, null);
      _poller.start();
    } catch (e) {
      _setPhase(_PayPhase.initiateFailed, _errorText(e));
    }
  }

  /// Restarts polling without sending a new payment request.
  void _checkAgain() {
    _setPhase(_PayPhase.polling, null);
    _poller.start();
  }

  /// Display only; failures just leave the details hidden.
  Future<void> _fetchShipmentDetails() async {
    try {
      final details = await context
          .read<AddShipmentBloc>()
          .addShipmentRepository
          .fetchShipmentDetails(widget.trackingNumber);
      if (mounted) setState(() => _shipmentDetails = details);
    } catch (_) {}
  }

  void _onPaid() {
    _setPhase(_PayPhase.success, null);
    final onPaid = widget.onPaid;
    if (onPaid != null) {
      onPaid(context);
      return;
    }
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) =>
            PrintShipmentScreen(trackingNumber: widget.trackingNumber),
      ),
    );
  }

  void _setPhase(_PayPhase phase, String? message) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _message = message;
    });
  }

  static String _errorText(Object e) {
    final text = e.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  String? _getBranchName(int? branchId) {
    if (branchId == null) return null;
    try {
      final branch = widget.branches.firstWhere(
        (b) => b.id == branchId,
        orElse: () => BranchModel(),
      );
      return branch.name;
    } catch (e) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = context.isDarkMode;

    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text(
          'Payment Status',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: context.palette.appBarBackground,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _buildStatusCard(),
            const SizedBox(height: 24),
            if (_shipmentDetails != null)
              _buildShipmentCard(_shipmentDetails!, isDarkMode),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard() {
    final waiting =
        _phase == _PayPhase.initiating || _phase == _PayPhase.polling;
    final (Color color, IconData icon, String title) = switch (_phase) {
      _PayPhase.initiating => (
          BrandColors.orange,
          Icons.send_to_mobile,
          'SENDING REQUEST'
        ),
      _PayPhase.polling => (BrandColors.orange, Icons.hourglass_empty, 'PENDING'),
      _PayPhase.success => (BrandColors.success, Icons.check_circle, 'SUCCESS'),
      _PayPhase.failed => (BrandColors.danger, Icons.cancel, 'FAILED'),
      _PayPhase.initiateFailed => (
          BrandColors.danger,
          Icons.error_outline,
          'REQUEST FAILED'
        ),
      _PayPhase.timedOut => (BrandColors.info, Icons.timer_off, 'NO CONFIRMATION'),
      _PayPhase.unknown ||
      _PayPhase.error =>
        (BrandColors.info, Icons.help_outline, 'STATUS UNCLEAR'),
    };
    final subtitle = _message ??
        switch (_phase) {
          _PayPhase.initiating => 'Sending the payment request...',
          _PayPhase.polling => 'Waiting for payment confirmation...',
          _ => null,
        };
    final retry = _phase == _PayPhase.failed ||
        _phase == _PayPhase.initiateFailed;
    final checkAgain = _phase == _PayPhase.timedOut ||
        _phase == _PayPhase.unknown ||
        _phase == _PayPhase.error;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Icon(icon, size: 64, color: Colors.white),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: Colors.white,
              letterSpacing: 1.2,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: Colors.white70),
            ),
          ],
          if (waiting) ...[
            const SizedBox(height: 16),
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ],
          if (retry || checkAgain) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: retry ? _initiatePayment : _checkAgain,
              icon: Icon(retry ? Icons.replay : Icons.refresh, color: color),
              label: Text(
                retry ? 'Retry payment' : 'Check again',
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildShipmentCard(PaymentInvoiceModel details, bool isDarkMode) {
    final senderBranchName =
        _getBranchName(details.senderBranchId) ?? details.senderBranch ?? 'N/A';
    final receiverBranchName = _getBranchName(details.receiverBranchId) ??
        details.receiverBranch ??
        'N/A';

    return Column(
      children: [
        // Tracking Number Card
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: context.palette.surface,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.local_shipping,
                      color: BrandColors.purpleMid,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Tracking Information',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildInfoRow(
                  'Tracking Number',
                  details.awb ?? 'N/A',
                  isDarkMode,
                  isBold: true,
                ),
                const SizedBox(height: 12),
                _buildInfoRow(
                  'Transaction Reference',
                  details.transactionReference ?? 'N/A',
                  isDarkMode,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Sender & Receiver Card
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: context.palette.surface,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.people,
                      color: BrandColors.purpleMid,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Sender & Receiver',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                // Sender Section
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: context.isDarkMode ? BrandColors.neutral900 : context.palette.accentMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.person_outline,
                            size: 20,
                            color: BrandColors.infoDeep,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Sender',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: BrandColors.infoDeep,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildInfoRow(
                        'Name',
                        details.senderName ?? 'N/A',
                        isDarkMode,
                      ),
                      const SizedBox(height: 8),
                      _buildInfoRow(
                        'Mobile',
                        details.senderMobile ?? 'N/A',
                        isDarkMode,
                      ),
                      const SizedBox(height: 8),
                      _buildInfoRow(
                        'Branch',
                        senderBranchName,
                        isDarkMode,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // Receiver Section
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDarkMode ? BrandColors.neutral900 : BrandColors.successSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.person,
                            size: 20,
                            color: BrandColors.successDeep,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Receiver',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: BrandColors.successDeep,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildInfoRow(
                        'Name',
                        details.receiverName ?? 'N/A',
                        isDarkMode,
                      ),
                      const SizedBox(height: 8),
                      _buildInfoRow(
                        'Mobile',
                        details.receiverMobile ?? 'N/A',
                        isDarkMode,
                      ),
                      const SizedBox(height: 8),
                      _buildInfoRow(
                        'Branch',
                        receiverBranchName,
                        isDarkMode,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Shipment Details Card
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: context.palette.surface,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.inventory_2,
                      color: BrandColors.purpleMid,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Shipment Details',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: _buildDetailBox(
                        'Weight',
                        '${details.qty ?? 0} ${details.unit ?? 'kg'}',
                        Icons.scale,
                        BrandColors.purpleMid,
                        isDarkMode,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildDetailBox(
                        'Boxes',
                        '${details.numBoxes ?? 0}',
                        Icons.inbox,
                        BrandColors.info,
                        isDarkMode,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildInfoRow(
                  'Description',
                  details.shipmentDescription ?? 'N/A',
                  isDarkMode,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Payment & Barcode Card
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: context.palette.surface,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.payment,
                      color: BrandColors.purpleMid,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Payment & Barcode',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        BrandColors.purpleSoft,
                        BrandColors.purpleSoft,
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Total Amount',
                            style: TextStyle(
                              fontSize: 14,
                              color: BrandColors.purpleMid,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'ETB ${details.totalAmount?.toStringAsFixed(2) ?? '0.00'}',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: BrandColors.purple,
                            ),
                          ),
                        ],
                      ),
                      if (details.barcodeUrl != null)
                        Container(
                          width: 120,
                          height: 80,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: BrandColors.purpleLight,
                              width: 2,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              details.barcodeUrl!,
                              fit: BoxFit.contain,
                              errorBuilder: (context, error, stackTrace) {
                                return const Center(
                                  child: Icon(
                                    Icons.image_not_supported,
                                    size: 32,
                                    color: BrandColors.neutral500,
                                  ),
                                );
                              },
                              loadingBuilder:
                                  (context, child, loadingProgress) {
                                if (loadingProgress == null) return child;
                                return const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value, bool isDarkMode,
      {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: BrandColors.neutral600,
            fontWeight: FontWeight.w500,
          ),
        ),
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: context.palette.textPrimary,
            ),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }

  Widget _buildDetailBox(String label, String value, IconData icon,
      Color color, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode
            ? BrandColors.neutral900
            : Color.alphaBlend(color.withValues(alpha: 0.10), Colors.white),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: color.withValues(alpha: 0.35),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: BrandColors.neutral600,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isDarkMode ? Colors.white : Color.lerp(color, Colors.black, 0.45)!,
            ),
          ),
        ],
      ),
    );
  }
}
