import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/core/utils/shipment_status_helper.dart';
import 'package:courier_app/features/home_delivery/data/model/home_delivery_model.dart';
import 'package:flutter/material.dart';

class HomeDeliveryTable extends StatelessWidget {
  final List<HomeDeliveryModel> deliveries;
  final void Function(HomeDeliveryModel delivery)? onAssign;
  final void Function(HomeDeliveryModel delivery)? onPay;
  final void Function(HomeDeliveryModel delivery)? onHudhud;

  const HomeDeliveryTable({
    super.key,
    required this.deliveries,
    this.onAssign,
    this.onPay,
    this.onHudhud,
  });

  @override
  Widget build(BuildContext context) {
    final isDarkMode = context.isDarkMode;
    final palette = AppPalette.forMode(isDarkMode);

    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: DataTable(
            headingRowColor: WidgetStateProperty.all(palette.surfaceMuted),
            columns: [
              _header('AWB', palette),
              _header('Status', palette),
              _header('Receiver', palette),
              _header('Phone', palette),
              _header('Messenger', palette),
              _header('ETA', palette),
              _header('Payment', palette),
              _header('Action', palette),
            ],
            rows: deliveries.map((delivery) {
              final statusCode = delivery.status ?? '';
              final showPay = ShipmentStatusHelper.shouldShowPayAction(
                shipmentStatusCode: statusCode,
                paymentStatus: delivery.paymentStatus,
              );
              final showAssign = delivery.canAssign && onAssign != null;
              final hudhudStatus = delivery.hudhudTransferStatus;
              final showHudhud = onHudhud != null &&
                  (delivery.awb?.isNotEmpty ?? false) &&
                  (!ShipmentStatusHelper.isDeliveredStatusCode(statusCode) ||
                      hudhudStatus != null);

              return DataRow(
                cells: [
                  DataCell(
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          delivery.awb ?? '-',
                          style: TextStyle(color: palette.textPrimary),
                        ),
                        if (hudhudStatus != null)
                          Text(
                            'HudHud: ${hudhudStatus.replaceAll('_', ' ')}',
                            style: TextStyle(
                              color: palette.accent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _statusColor(statusCode),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        ShipmentStatusHelper.displayLabelForCode(statusCode),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                  _cell(delivery.receiverName ?? '-', palette),
                  _cell(delivery.receiverMobile ?? '-', palette),
                  _cell(delivery.messengerName ?? '-', palette),
                  _cell(delivery.estimatedDeliveryTime ?? '-', palette),
                  _cell(delivery.paymentStatus ?? '-', palette),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (showAssign)
                          IconButton(
                            icon: Icon(
                              Icons.person_add_alt_1,
                              color: palette.accent,
                              size: 20,
                            ),
                            tooltip: 'Assign',
                            onPressed: () => onAssign!(delivery),
                          ),
                        if (showHudhud)
                          IconButton(
                            icon: Icon(
                              Icons.two_wheeler,
                              color: palette.accent,
                              size: 20,
                            ),
                            tooltip: 'HudHud Delivery',
                            onPressed: () => onHudhud!(delivery),
                          ),
                        if (showPay && onPay != null)
                          IconButton(
                            icon: Icon(
                              Icons.payment,
                              size: 20,
                              color: BrandColors.warningDeep,
                            ),
                            tooltip: 'Pay',
                            onPressed: () => onPay!(delivery),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  DataColumn _header(String label, AppPalette palette) {
    return DataColumn(
      label: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  DataCell _cell(String text, AppPalette palette) {
    return DataCell(
      Text(text, style: TextStyle(color: palette.textPrimary)),
    );
  }

  Color _statusColor(String code) {
    switch (code.toUpperCase()) {
      case 'PAR':
        return BrandColors.purpleMid;
      case 'R4P':
        return BrandColors.orange;
      case 'ASSIGNED':
        return BrandColors.info;
      case 'DELIVERED':
        return BrandColors.success;
      case 'OVERDUE':
        return BrandColors.danger;
      default:
        return BrandColors.neutral500;
    }
  }
}
