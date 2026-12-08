import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import '../../model/customer_shipment_history_item.dart';
import '../../model/track_shipment_model.dart';
import 'package:intl/intl.dart';
import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/core/utils/branch_name_resolver.dart';
import 'package:courier_app/core/utils/shipment_status_helper.dart';
import '../../../branches/model/branches_model.dart';

class TrackShipmentWidgets {
  static Widget buildShimmerEffect(BuildContext context) {
    final isDarkMode = context.isDarkMode;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Shimmer.fromColors(
        baseColor: isDarkMode ? BrandColors.neutral800 : AppPalette.forMode(isDarkMode).border,
        highlightColor: isDarkMode ? BrandColors.neutral700 : AppPalette.forMode(isDarkMode).surfaceMuted,
        child: Column(
          children: [
            // Header shimmer
            Container(
              height: 120,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(height: 16),
            // Details shimmer
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: List.generate(
                  4,
                  (index) => Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      children: [
                        Container(
                          width: 100,
                          height: 20,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 20,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Timeline shimmer
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: List.generate(
                  3,
                  (index) => Row(
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          height: 40,
                          margin: const EdgeInsets.only(bottom: 16),
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget buildTrackingDetails({
    required bool isDarkMode,
    required List<TrackShipmentModel> shipments,
    List<BranchesModel>? branches,
    Function(String awb)? onDeliver,
    Function(String awb)? onPay,
    Function(String awb)? onChangePaymentMethod,
    bool isPaymentActionLoading = false,
  }) {
    final mainShipment = shipments.first;
    final latestShipment = _latestShipmentForActions(shipments);
    final paymentShipment = _shipmentWithPaymentDetails(shipments);
    final canPay = ShipmentStatusHelper.shouldShowPayBeforeDeliverAction(
      shipmentStatusCode: latestShipment.statusCode,
      shipmentStatusLabel: latestShipment.statusDescription,
      paymentStatus: paymentShipment.paymentStatus,
      paymentMode: paymentShipment.method,
    );
    // Post-delivery payment method change (spec 9): DEL shipments only.
    final canChangePaymentMethod = ShipmentStatusHelper.isAlreadyDelivered(
      shipmentStatusCode: latestShipment.statusCode,
      shipmentStatusLabel: latestShipment.statusDescription,
    );
    final canDeliver = !canPay &&
        ShipmentStatusHelper.shouldShowDeliverAction(
          shipmentStatusCode: latestShipment.statusCode,
          shipmentStatusLabel: latestShipment.statusDescription,
          paymentStatus: paymentShipment.paymentStatus,
          paymentMode: paymentShipment.method,
        );

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (canDeliver && onDeliver != null) ...[
              _buildDeliverCta(
                isDarkMode: isDarkMode,
                shipment: mainShipment,
                onDeliver: onDeliver,
              ),
              const SizedBox(height: 16),
            ],
            if (canPay && onPay != null) ...[
              _buildPayCta(
                isDarkMode: isDarkMode,
                shipment: mainShipment,
                onPay: onPay,
                isLoading: isPaymentActionLoading,
              ),
              const SizedBox(height: 16),
            ],
            if (canChangePaymentMethod && onChangePaymentMethod != null) ...[
              OutlinedButton.icon(
                onPressed: () => onChangePaymentMethod(mainShipment.awb),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Change payment method'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            _buildHeaderCard(isDarkMode, mainShipment),
            const SizedBox(height: 16),
            _buildShipmentInfoCard(isDarkMode, mainShipment, branches),
            const SizedBox(height: 16),
            _buildPaymentCard(isDarkMode, paymentShipment),
            const SizedBox(height: 16),
            if (mainShipment.barcodeUrl != null)
              _buildBarcodeCard(isDarkMode, mainShipment),
            if (mainShipment.barcodeUrl != null) const SizedBox(height: 16),
            _buildTimelineCard(isDarkMode, shipments, branches),
          ],
        ),
      ),
    );
  }

  /// Uses the newest timeline entry for deliver/pay actions, not the oldest.
  static TrackShipmentModel _latestShipmentForActions(
    List<TrackShipmentModel> shipments,
  ) {
    if (shipments.length <= 1) return shipments.first;

    TrackShipmentModel latest = shipments.first;
    DateTime? latestTime;

    for (final shipment in shipments) {
      final createdAt = shipment.createdAt.trim();
      if (createdAt.isEmpty) continue;

      try {
        final parsed = DateTime.parse(createdAt);
        if (latestTime == null || parsed.isAfter(latestTime)) {
          latestTime = parsed;
          latest = shipment;
        }
      } catch (_) {
        // Ignore unparsable timestamps.
      }
    }

    return latestTime != null ? latest : shipments.last;
  }

  /// Timeline entries after the first often only include a shipment ID, not
  /// payment fields. Use the entry that still has payment data for Pay/Deliver.
  static TrackShipmentModel _shipmentWithPaymentDetails(
    List<TrackShipmentModel> shipments,
  ) {
    TrackShipmentModel? fallback;

    for (final shipment in shipments) {
      final hasPaymentStatus =
          shipment.paymentStatus != null &&
              shipment.paymentStatus!.trim().isNotEmpty;
      if (hasPaymentStatus) {
        return shipment;
      }

      if (fallback == null && shipment.method.trim().isNotEmpty) {
        fallback = shipment;
      }
    }

    return fallback ?? shipments.first;
  }

  static String? _getBranchName(int? branchId, List<BranchesModel>? branches) {
    if (branchId == null || branches == null) return null;
    try {
      final branch = branches.firstWhere((b) => b.id == branchId);
      final name = branch.name.trim();
      if (name.isNotEmpty) return name;
      return null;
    } catch (e) {
      return null;
    }
  }

  static String _displayBranch({
    String? parsedName,
    int? branchId,
    List<BranchesModel>? branches,
    String? awb,
  }) {
    final resolved = BranchNameResolver.resolve(
      name: parsedName,
      branchId: branchId,
      branchNamesById: branches != null
          ? BranchNameResolver.lookupFromBranches(branches)
          : null,
      branches: branches,
      awb: awb,
    );
    if (resolved.isNotEmpty) return resolved;

    final fromList = _getBranchName(branchId, branches);
    if (fromList != null && fromList.isNotEmpty) return fromList;
    if (parsedName != null && parsedName.trim().isNotEmpty) {
      return parsedName.trim();
    }
    return '—';
  }

  static Widget _buildHeaderCard(bool isDarkMode, TrackShipmentModel shipment) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            BrandColors.purpleMid,
            BrandColors.purpleMid,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: BrandColors.purpleMid.withOpacity(0.3),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.local_shipping,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Tracking Number',
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.white70,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      shipment.awb,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              if (shipment.shipmentType != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    shipment.shipmentType!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (shipment.shipmentType != null) const SizedBox(width: 8),
              if (shipment.statusCode != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    shipment.statusCode!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _buildShipmentInfoCard(bool isDarkMode,
      TrackShipmentModel shipment, List<BranchesModel>? branches) {
    final originBranch = _displayBranch(
      parsedName: shipment.senderBranchName,
      branchId: shipment.senderBranchId,
      branches: branches,
      awb: shipment.awb,
    );
    final destinationBranch = _displayBranch(
      parsedName: shipment.receiverBranchName ?? shipment.name,
      branchId: shipment.receiverBranchId,
      branches: branches,
    );

    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      color: AppPalette.forMode(isDarkMode).surface,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.info_outline,
                  color: BrandColors.purpleMid,
                  size: 24,
                ),
                const SizedBox(width: 12),
                const Text(
                  'Shipment Information',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _buildRouteBanner(
              isDarkMode: isDarkMode,
              origin: originBranch,
              destination: destinationBranch,
            ),
            if (shipment.shelfLabel != null) ...[
              const SizedBox(height: 12),
              _buildShelfBadge(
                isDarkMode: isDarkMode,
                binCode: shipment.binCode,
                shelfCode: shipment.shelfCode,
                shelfLabel: shipment.shelfLabel!,
              ),
            ],
            const SizedBox(height: 20),
            // Sender Section
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDarkMode ? BrandColors.neutral900 : AppPalette.forMode(isDarkMode).accentMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.person_outline,
                          size: 20, color: BrandColors.infoDeep),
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
                  _buildInfoRow('Name', shipment.senderName, isDarkMode),
                  const SizedBox(height: 8),
                  _buildInfoRow('Mobile', shipment.senderMobile, isDarkMode),
                  const SizedBox(height: 8),
                  _buildInfoRow('Origin', originBranch, isDarkMode),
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
                      Icon(Icons.person, size: 20, color: BrandColors.successDeep),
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
                  _buildInfoRow('Name', shipment.receiverName, isDarkMode),
                  const SizedBox(height: 8),
                  _buildInfoRow('Mobile', shipment.receiverMobile, isDarkMode),
                  const SizedBox(height: 8),
                  _buildInfoRow('Destination', destinationBranch, isDarkMode),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // Shipment Details
            Row(
              children: [
                if (shipment.deliveryType != null)
                  Expanded(
                    child: _buildDetailChip(
                      Icons.local_shipping,
                      shipment.deliveryType!,
                      BrandColors.info,
                      isDarkMode,
                    ),
                  ),
                if (shipment.deliveryType != null) const SizedBox(width: 12),
                if (shipment.transportMode != null)
                  Expanded(
                    child: _buildDetailChip(
                      Icons.directions_car,
                      shipment.transportMode!,
                      BrandColors.purpleMid,
                      isDarkMode,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _buildInfoRow('Description',
                _stripHtmlTags(shipment.shipmentDescription), isDarkMode),
            const SizedBox(height: 12),
            Row(
              children: [
                if (shipment.qty != null && shipment.unit != null)
                  Expanded(
                    child: _buildDetailBox(
                      'Weight',
                      '${shipment.qty} ${shipment.unit}',
                      Icons.scale,
                      BrandColors.info,
                      isDarkMode,
                    ),
                  ),
                if (shipment.qty != null && shipment.unit != null)
                  const SizedBox(width: 12),
                if (shipment.numBoxes != null)
                  Expanded(
                    child: _buildDetailBox(
                      'Boxes',
                      '${shipment.numBoxes}',
                      Icons.inbox,
                      BrandColors.orange,
                      isDarkMode,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _formatTrackedAmount(TrackShipmentModel shipment) {
    final formatter = NumberFormat('#,##0.00');
    if (shipment.totalAmount != null) {
      return 'ETB ${formatter.format(shipment.totalAmount)}';
    }
    final netFee = shipment.netFee.trim();
    final parsed = double.tryParse(netFee.replaceAll(',', ''));
    if (parsed != null) {
      return 'ETB ${formatter.format(parsed)}';
    }
    return netFee.isEmpty ? 'ETB 0.00' : 'ETB $netFee';
  }

  static Widget _buildPaymentCard(
      bool isDarkMode, TrackShipmentModel shipment) {
    final palette = AppPalette.forMode(isDarkMode);
    final paymentStatusLabel = shipment.paymentStatus?.trim().isNotEmpty == true
        ? shipment.paymentStatus!.trim()
        : (ShipmentStatusHelper.isCodPaymentMode(shipment.method)
            ? 'PENDING'
            : 'UNKNOWN');
    final isPending = paymentStatusLabel == 'PENDING';
    final isSuccess =
        paymentStatusLabel == 'SUCCESS' || paymentStatusLabel == 'PAID';
    final tintColors = isSuccess
        ? [palette.successSoft, palette.successSoft]
        : isPending
            ? [palette.accentMuted, palette.accentMuted]
            : [palette.infoSoft, palette.infoSoft];

    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      color: AppPalette.forMode(isDarkMode).surface,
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
                  'Payment Information',
                  style: TextStyle(
                    fontSize: 20,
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
                  colors: tintColors,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total Amount',
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _formatTrackedAmount(shipment),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: isSuccess
                            ? BrandColors.success
                            : isPending
                                ? BrandColors.orange
                                : BrandColors.info,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        paymentStatusLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (shipment.paymentStatusDescription != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      shipment.paymentStatusDescription!,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                  if (shipment.transactionReference != null) ...[
                    const SizedBox(height: 8),
                    _buildInfoRow(
                      'Transaction Ref',
                      shipment.transactionReference!,
                      isDarkMode,
                      palette: palette,
                    ),
                  ],
                  if (shipment.method.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildInfoRow(
                      'Payment Method',
                      shipment.method,
                      isDarkMode,
                      palette: palette,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildBarcodeCard(
      bool isDarkMode, TrackShipmentModel shipment) {
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      color: AppPalette.forMode(isDarkMode).surface,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.qr_code,
                  color: BrandColors.purpleMid,
                  size: 24,
                ),
                const SizedBox(width: 12),
                const Text(
                  'Barcode',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: BrandColors.purpleLight,
                    width: 2,
                  ),
                ),
                child: Image.network(
                  shipment.barcodeUrl!,
                  width: 250,
                  height: 120,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    return const SizedBox(
                      width: 250,
                      height: 120,
                      child: Center(
                        child: Icon(
                          Icons.image_not_supported,
                          size: 48,
                          color: BrandColors.neutral500,
                        ),
                      ),
                    );
                  },
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return const SizedBox(
                      width: 250,
                      height: 120,
                      child: Center(
                        child: CircularProgressIndicator(),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildTimelineCard(
    bool isDarkMode,
    List<TrackShipmentModel> shipments,
    List<BranchesModel>? branches,
  ) {
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      color: AppPalette.forMode(isDarkMode).surface,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.timeline,
                  color: BrandColors.purpleMid,
                  size: 24,
                ),
                const SizedBox(width: 12),
                const Text(
                  'Shipment Status Timeline',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: shipments.length,
              itemBuilder: (context, index) {
                final shipment = shipments[index];
                return _buildTimelineItem(
                  isDarkMode: isDarkMode,
                  description: shipment.description.isNotEmpty
                      ? shipment.description
                      : (shipment.statusDescription ?? 'Status update'),
                  time: shipment.createdAt,
                  user: shipment.addedByFirstName != null
                      ? '${shipment.addedByFirstName} ${shipment.addedByLastName ?? ''}'
                          .trim()
                      : shipment.updatedBy,
                  branchName: shipment.addedByBranchName?.trim().isNotEmpty ==
                          true
                      ? shipment.addedByBranchName
                      : _getBranchName(
                          shipment.addedByBranchId,
                          branches,
                        ),
                  isLast: index == shipments.length - 1,
                  statusCode: shipment.statusCode,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildDeliverCta({
    required bool isDarkMode,
    required TrackShipmentModel shipment,
    required Function(String awb) onDeliver,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDarkMode
              ? [BrandColors.successDeep, BrandColors.success]
              : [BrandColors.success, BrandColors.success],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: BrandColors.success.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton.icon(
        onPressed: () => onDeliver(shipment.awb),
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          shadowColor: Colors.transparent,
          minimumSize: const Size.fromHeight(56),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: const Icon(Icons.local_shipping, size: 22),
        label: const Text(
          'Deliver Shipment',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  static Widget _buildPayCta({
    required bool isDarkMode,
    required TrackShipmentModel shipment,
    required Function(String awb) onPay,
    required bool isLoading,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDarkMode
              ? [BrandColors.orangeDeep, BrandColors.orange]
              : [BrandColors.orangeDeep, BrandColors.orange],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: BrandColors.orange.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton.icon(
        onPressed: isLoading ? null : () => onPay(shipment.awb),
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          shadowColor: Colors.transparent,
          disabledForegroundColor: Colors.white70,
          minimumSize: const Size.fromHeight(56),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : const Icon(Icons.payment, size: 22),
        label: const Text(
          'Pay Shipment',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  static Widget _buildTimelineItem({
    required bool isDarkMode,
    required String description,
    required String time,
    required String user,
    String? branchName,
    required bool isLast,
    String? statusCode,
  }) {
    final formattedTime = _formatDateTime(time);
    final statusColor = _getStatusColor(statusCode);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppPalette.forMode(isDarkMode).surface,
                    width: 3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: statusColor.withOpacity(0.5),
                      blurRadius: 8,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.check,
                  size: 14,
                  color: Colors.white,
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 3,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          statusColor,
                          statusColor.withOpacity(0.3),
                        ],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    description.trim(),
                    style: TextStyle(
                      color: AppPalette.forMode(isDarkMode).textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        Icons.access_time,
                        size: 14,
                        color: BrandColors.neutral600,
                      ),
                      Text(
                        formattedTime,
                        style: TextStyle(
                          color: BrandColors.neutral600,
                          fontSize: 12,
                        ),
                      ),
                      if (user.isNotEmpty) ...[
                        Icon(
                          Icons.person,
                          size: 14,
                          color: BrandColors.neutral600,
                        ),
                        Text(
                          'user: $user',
                          style: TextStyle(
                            color: BrandColors.neutral600,
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (branchName != null && branchName.isNotEmpty) ...[
                        Icon(
                          Icons.store,
                          size: 14,
                          color: BrandColors.neutral600,
                        ),
                        Text(
                          'branch: $branchName',
                          style: TextStyle(
                            color: BrandColors.neutral600,
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Color _getStatusColor(String? statusCode) {
    switch (statusCode?.toUpperCase()) {
      case 'PAR':
        return BrandColors.orange;
      case 'SUCCESS':
      case 'COMPLETED':
        return BrandColors.success;
      case 'PENDING':
        return BrandColors.info;
      default:
        return BrandColors.purpleMid;
    }
  }

  static String _formatDateTime(String? dateTimeStr) {
    if (dateTimeStr == null || dateTimeStr.isEmpty) return '';

    try {
      final dateTime = DateTime.parse(dateTimeStr);
      return DateFormat('MM/dd/yyyy, hh:mm:ss a').format(dateTime);
    } catch (e) {
      return dateTimeStr;
    }
  }

  static String _stripHtmlTags(String htmlString) {
    if (htmlString.isEmpty) return '';
    return htmlString
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .trim();
  }

  static Widget _buildRouteBanner({
    required bool isDarkMode,
    required String origin,
    required String destination,
  }) {
    final palette = AppPalette.forMode(isDarkMode);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDarkMode
              ? [
                  BrandColors.purpleMid.withValues(alpha: 0.35),
                  BrandColors.info.withValues(alpha: 0.25),
                ]
              : [
                  BrandColors.purpleSoft,
                  BrandColors.infoSoft,
                ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDarkMode
              ? BrandColors.purpleMid.withValues(alpha: 0.4)
              : BrandColors.purpleSoft,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'From',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  origin,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(
              Icons.arrow_forward_rounded,
              color: palette.accent,
              size: 22,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'To',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  destination,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildShelfBadge({
    required bool isDarkMode,
    required String? binCode,
    required String? shelfCode,
    required String shelfLabel,
  }) {
    final palette = AppPalette.forMode(isDarkMode);
    final bin = binCode?.trim() ?? '';
    final code = shelfCode?.trim() ?? '';
    final hasSplit = bin.isNotEmpty && code.isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDarkMode
              ? [
                  BrandColors.success.withValues(alpha: 0.35),
                  BrandColors.info.withValues(alpha: 0.25),
                ]
              : [
                  BrandColors.successSoft,
                  BrandColors.infoSoft,
                ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDarkMode
              ? BrandColors.success.withValues(alpha: 0.45)
              : BrandColors.successLight,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: isDarkMode
                  ? BrandColors.success.withValues(alpha: 0.2)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDarkMode
                    ? BrandColors.success.withValues(alpha: 0.35)
                    : BrandColors.successLight,
              ),
            ),
            child: Icon(
              Icons.grid_view_rounded,
              color: isDarkMode
                  ? BrandColors.successLight
                  : BrandColors.success,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shelf location',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                if (hasSplit) ...[
                  Text(
                    bin,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                      color: isDarkMode
                          ? BrandColors.successLight
                          : BrandColors.success,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    code,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                ] else
                  Text(
                    shelfLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                      color: isDarkMode
                          ? BrandColors.successLight
                          : BrandColors.success,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isDarkMode
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              'BIN',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: isDarkMode
                    ? BrandColors.successLight
                    : BrandColors.success,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildInfoRow(
    String label,
    String value,
    bool isDarkMode, {
    AppPalette? palette,
  }) {
    final p = palette ?? AppPalette.forMode(isDarkMode);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: p.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }

  static Widget _buildDetailChip(
      IconData icon, String label, Color color, bool isDarkMode) {
    return Container(
      padding: const EdgeInsets.all(12),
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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDarkMode ? Colors.white : Color.lerp(color, Colors.black, 0.45)!,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildDetailBox(String label, String value, IconData icon,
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

  static Widget buildCustomerHistoryList({
    required BuildContext context,
    required List<CustomerShipmentHistoryItem> items,
    required ValueChanged<String> onSelect,
  }) {
    final palette = context.palette;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = items[index];
        final dateLabel = _formatHistoryDate(item.awbDate);
        final status = item.statusLabel;
        return Material(
          color: palette.surface,
          borderRadius: BorderRadius.circular(16),
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.08),
          child: InkWell(
            onTap: () => onSelect(item.awb),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.accentMuted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.inventory_2_outlined,
                      color: palette.accent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.awb,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: palette.textPrimary,
                          ),
                        ),
                        if (status.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            status,
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ],
                        if (item.origin != null || item.destination != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${item.origin ?? '—'} → ${item.destination ?? '—'}',
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (dateLabel != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            dateLabel,
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String? _formatHistoryDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    return DateFormat('dd MMM yyyy, HH:mm').format(parsed);
  }
}
