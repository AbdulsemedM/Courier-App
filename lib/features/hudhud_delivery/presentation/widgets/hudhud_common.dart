import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

final _money = NumberFormat('#,##0.00');

String formatEtb(double? amount) => '${_money.format(amount ?? 0)} ETB';

enum HudhudTone { info, success, warning, danger }

/// A tinted message box.
class HudhudBanner extends StatelessWidget {
  const HudhudBanner({
    super.key,
    required this.tone,
    required this.text,
    this.title,
    this.icon,
  });

  final HudhudTone tone;
  final String text;
  final String? title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (fg, bg, defaultIcon) = switch (tone) {
      HudhudTone.info => (p.info, p.infoSoft, Icons.info_outline),
      HudhudTone.success => (p.success, p.successSoft, Icons.check_circle_outline),
      HudhudTone.warning => (p.warning, p.warningSoft, Icons.warning_amber_rounded),
      HudhudTone.danger => (p.danger, p.dangerSoft, Icons.error_outline),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? defaultIcon, color: fg, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: TextStyle(fontWeight: FontWeight.w600, color: fg),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(text, style: TextStyle(color: p.textPrimary, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A label/value line used in the payment summary.
class HudhudSummaryRow extends StatelessWidget {
  const HudhudSummaryRow({
    super.key,
    required this.label,
    required this.value,
    this.emphasis = false,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool emphasis;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      color: muted ? p.textSecondary : p.textPrimary,
      fontWeight: emphasis ? FontWeight.w700 : FontWeight.w400,
      fontSize: emphasis ? 15 : 14,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

/// A rounded box grouping related lines.
class HudhudSection extends StatelessWidget {
  const HudhudSection({super.key, required this.children, this.title});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(
              title!,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: p.textSecondary,
                fontSize: 12,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
          ],
          ...children,
        ],
      ),
    );
  }
}

/// Rider name, phone (tap to call), plate and live status.
class HudhudRiderCard extends StatelessWidget {
  const HudhudRiderCard({super.key, required this.transfer});

  final HudhudTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = transfer;
    if (!t.hasRider) {
      return HudhudBanner(
        tone: HudhudTone.info,
        icon: Icons.hourglass_top_rounded,
        text: 'Waiting for a HudHud Delivery rider to accept'
            '${t.riderStatus != null ? ' · ${t.riderStatus}' : '…'}',
      );
    }
    return HudhudSection(
      title: 'RIDER',
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: p.accent.withValues(alpha: 0.15),
              child: Icon(Icons.two_wheeler, color: p.accent, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.riderName ?? 'Rider',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  Text(
                    [
                      if (t.riderPhone != null) t.riderPhone!,
                      if (t.vehiclePlate != null) 'Plate: ${t.vehiclePlate}',
                    ].join(' · '),
                    style: TextStyle(color: p.textSecondary, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (t.riderPhone != null)
              IconButton(
                tooltip: 'Call rider',
                icon: Icon(Icons.call, color: p.accent),
                onPressed: () =>
                    launchUrl(Uri(scheme: 'tel', path: t.riderPhone)),
              ),
          ],
        ),
        if (t.riderStatus != null) ...[
          const SizedBox(height: 6),
          Text(
            t.riderStatus!,
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
        ],
      ],
    );
  }
}

/// A 6-digit numeric code input (driver OTP, return code).
class HudhudCodeField extends StatelessWidget {
  const HudhudCodeField({
    super.key,
    required this.controller,
    required this.label,
    this.enabled = true,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      maxLength: 6,
      autocorrect: false,
      enableSuggestions: false,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: TextStyle(
        fontSize: 24,
        letterSpacing: 10,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: label,
        counterText: '',
        filled: true,
        fillColor: p.surfaceMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      onSubmitted: (_) => onSubmitted?.call(),
    );
  }
}

/// Full-width primary action with a spinner while [busy].
class HudhudPrimaryButton extends StatelessWidget {
  const HudhudPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ElevatedButton(
      onPressed: busy ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: Colors.white,
        disabledBackgroundColor: p.accent.withValues(alpha: 0.35),
        disabledForegroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: busy
          ? const SizedBox(
              height: 22,
              width: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          : Text(label),
    );
  }
}

/// Error text for an action, with attempts remaining when known.
String hudhudErrorText(HudhudError e) {
  final attempts = e.attemptsRemaining;
  if (attempts == null || e.message.toLowerCase().contains('attempt')) {
    return e.message;
  }
  return '${e.message} · $attempts attempt${attempts == 1 ? '' : 's'} remaining';
}
