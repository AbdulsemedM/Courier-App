import 'dart:async';

import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_api.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/logic/maps_link_parser.dart';
import 'package:courier_app/features/hudhud_delivery/logic/pickup_location.dart';
import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:courier_app/features/hudhud_delivery/presentation/widgets/hudhud_common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Step 1 of the sheet: where to deliver, what is in the parcel, which other
/// AWBs to send along, and the estimate. Sends the request itself and
/// reports the new transfer through [onCreated].
class HudhudRequestForm extends StatefulWidget {
  const HudhudRequestForm({
    super.key,
    required this.api,
    required this.awb,
    required this.coverage,
    required this.coverageError,
    required this.prefill,
    required this.candidates,
    required this.onCreated,
    this.previous,
  });

  final HudhudDeliveryApi api;
  final String awb;
  final Coverage? coverage;
  final String? coverageError;
  final ShipmentPrefill? prefill;
  final List<BundleCandidate> candidates;

  /// The last transfer when it was RETURNED (shown as a note).
  final HudhudTransfer? previous;

  /// Called with the new transfer for [awb] (may be null if the backend did
  /// not echo it) and a message to show.
  final void Function(HudhudTransfer? transfer, String message) onCreated;

  @override
  State<HudhudRequestForm> createState() => _HudhudRequestFormState();
}

class _HudhudRequestFormState extends State<HudhudRequestForm> {
  final _link = TextEditingController();
  final _value = TextEditingController();
  final _weight = TextEditingController();
  final _description = TextEditingController();
  final _instructions = TextEditingController();

  Timer? _linkDebounce;
  Timer? _estimateDebounce;
  int _linkGeneration = 0;
  int _estimateGeneration = 0;

  LatLng? _coords;
  bool _resolving = false;
  String? _linkError;

  DeliveryEstimate? _estimate;
  bool _estimating = false;
  String? _estimateError;

  PickupFix? _pickup;
  bool _locating = true;

  final Set<String> _selected = {};
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final prefill = widget.prefill;
    if (prefill != null) {
      _value.text = _plain(codAmountForShipment(prefill));
      final w = prefill.weightKg;
      if (w != null) _weight.text = _plain(w);
      _description.text = prefill.description;
    }
    _weight.addListener(_scheduleEstimate);
    _readPickup();
  }

  @override
  void dispose() {
    _linkDebounce?.cancel();
    _estimateDebounce?.cancel();
    _link.dispose();
    _value.dispose();
    _weight.dispose();
    _description.dispose();
    _instructions.dispose();
    super.dispose();
  }

  static String _plain(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static double? _parse(String s) => double.tryParse(s.trim().replaceAll(',', ''));

  Future<void> _readPickup() async {
    final fix = await readPickupLocation();
    if (!mounted) return;
    setState(() {
      _pickup = fix;
      _locating = false;
    });
  }

  // ---- Delivery location -------------------------------------------------

  void _onLinkChanged(String text) {
    _linkDebounce?.cancel();
    final generation = ++_linkGeneration;
    setState(() {
      _coords = null;
      _linkError = null;
      _estimate = null;
      _estimateError = null;
      _resolving = text.trim().isNotEmpty;
    });
    if (text.trim().isEmpty) return;
    _linkDebounce = Timer(const Duration(milliseconds: 500), () async {
      final coords = await resolveMapsLink(text);
      if (!mounted || generation != _linkGeneration) return;
      setState(() {
        _resolving = false;
        _coords = coords;
        _linkError = coords == null
            ? 'No coordinates found. In Google Maps, long-press the exact '
                'spot to drop a pin, then share that link.'
            : null;
      });
      if (coords != null) _runEstimate();
    });
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    _link.text = text;
    _onLinkChanged(text);
  }

  // ---- Estimate ----------------------------------------------------------

  double get _bundleWeight {
    var w = _parse(_weight.text) ?? 0;
    for (final c in widget.candidates) {
      if (_selected.contains(c.awb)) w += c.packageWeight ?? 0;
    }
    return w;
  }

  void _scheduleEstimate() {
    if (_coords == null) return;
    _estimateDebounce?.cancel();
    _estimateDebounce = Timer(const Duration(milliseconds: 600), _runEstimate);
  }

  Future<void> _runEstimate() async {
    final coords = _coords;
    if (coords == null) return;
    final weight = _bundleWeight;
    final generation = ++_estimateGeneration;
    setState(() {
      _estimating = true;
      _estimateError = null;
    });
    try {
      final e = await widget.api.estimate(
        latitude: coords.latitude,
        longitude: coords.longitude,
        weight: weight > 0 ? weight : 1,
        awb: widget.awb,
      );
      if (!mounted || generation != _estimateGeneration) return;
      setState(() {
        _estimate = e;
        _estimating = false;
        _estimateError = e == null ? 'No estimate returned' : null;
      });
    } catch (e) {
      if (!mounted || generation != _estimateGeneration) return;
      setState(() {
        _estimating = false;
        _estimateError = HudhudError.from(e).message;
      });
    }
  }

  // ---- Submit ------------------------------------------------------------

  bool get _notServed => widget.coverage != null && !widget.coverage!.deliverable;

  double get _selectedCod => widget.candidates
      .where((c) => _selected.contains(c.awb))
      .fold(0.0, (sum, c) => sum + c.codAmount);

  String? _validate() {
    if (_notServed) return widget.coverage!.message ?? 'Not served';
    if (_coords == null) return 'Add the delivery location';
    final w = _parse(_weight.text);
    if (w == null || w <= 0) return 'Enter the package weight';
    final v = _parse(_value.text);
    if (v == null || v < 0) return 'Enter the package value (0 if prepaid)';
    if (_description.text.trim().isEmpty) return 'Enter a package description';
    return null;
  }

  Future<void> _submit() async {
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final coords = _coords!;
    final pickup = _pickup?.position;
    final bundle = _selected.isNotEmpty;
    final request = TransferRequest(
      deliveryLocation: _link.text,
      deliveryLatitude: coords.latitude,
      deliveryLongitude: coords.longitude,
      pickupLatitude: pickup?.latitude,
      pickupLongitude: pickup?.longitude,
      packageValue: _parse(_value.text)! + (bundle ? _selectedCod : 0),
      packageWeight: bundle ? _bundleWeight : _parse(_weight.text)!,
      packageDescription: bundle
          ? '${_description.text.trim()} (+${_selected.length} more)'
          : _description.text,
      specialInstructions: _instructions.text,
    );

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (!bundle) {
        final t = await widget.api.createTransfer(widget.awb, request);
        if (!mounted) return;
        widget.onCreated(t, 'HudHud Delivery request sent');
      } else {
        final awbs = [widget.awb, ..._selected];
        final result = await widget.api.createBundle(awbs, request);
        if (!mounted) return;
        final mine = result.shipments
            .where((s) => s.awb == widget.awb)
            .cast<HudhudTransfer?>()
            .firstWhere((_) => true, orElse: () => null);
        widget.onCreated(
          mine,
          '${awbs.length} AWBs sent together'
          '${result.bundleId != null ? ' · ${result.bundleId}' : ''}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = HudhudError.from(e).message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ---- UI ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = 1 + _selected.length;
    final cod = (_parse(_value.text) ?? 0) + _selectedCod;
    final fee = _estimate?.cost;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.previous != null) ...[
          HudhudBanner(
            tone: HudhudTone.info,
            title: 'Returned to branch',
            text: 'The last HudHud Delivery attempt came back'
                '${widget.previous!.returnConfirmedAt != null ? ' (${widget.previous!.returnConfirmedAt})' : ''}. '
                'You can send it again; check the location first.',
          ),
          const SizedBox(height: 12),
        ],
        _coverageBanner(),
        const SizedBox(height: 16),
        _label('Delivery location', p),
        TextField(
          controller: _link,
          keyboardType: TextInputType.url,
          style: TextStyle(color: p.textPrimary),
          onChanged: _onLinkChanged,
          decoration: _input(p, 'Paste a Google Maps link').copyWith(
            suffixIcon: IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste),
              onPressed: _pasteLink,
            ),
          ),
        ),
        const SizedBox(height: 6),
        _linkStatus(p),
        const SizedBox(height: 4),
        _pickupStatus(p),
        const SizedBox(height: 16),
        _label('Package', p),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(color: p.textPrimary),
                onChanged: (_) => setState(() {}),
                decoration: _input(p, 'Value / COD (ETB)'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(color: p.textPrimary),
                decoration: _input(p, 'Weight (kg)'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _description,
          style: TextStyle(color: p.textPrimary),
          decoration: _input(p, 'Description'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _instructions,
          style: TextStyle(color: p.textPrimary),
          maxLines: 2,
          decoration: _input(p, 'Special instructions (optional)'),
        ),
        if (widget.candidates.isNotEmpty) ...[
          const SizedBox(height: 16),
          _label('Send with other parcels for this receiver', p),
          ...widget.candidates.map((c) => CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: p.accent,
                value: _selected.contains(c.awb),
                onChanged: (on) {
                  setState(() {
                    on == true ? _selected.add(c.awb) : _selected.remove(c.awb);
                  });
                  _scheduleEstimate();
                },
                title: Text(
                  c.awb,
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  [
                    if (c.description != null) c.description!,
                    'COD ${formatEtb(c.codAmount)}',
                  ].join(' · '),
                  style: TextStyle(color: p.textSecondary),
                ),
              )),
          Text(
            'Each AWB keeps its own tracking and its own driver OTP.',
            style: TextStyle(color: p.textSecondary, fontSize: 12),
          ),
        ],
        const SizedBox(height: 16),
        HudhudSection(
          title: 'PAYMENT',
          children: [
            HudhudSummaryRow(label: 'COD', value: formatEtb(cod)),
            HudhudSummaryRow(
              label: 'Est. delivery fee',
              value: _estimating
                  ? '…'
                  : fee != null
                      ? formatEtb(fee)
                      : '—',
            ),
            if (fee != null && count > 1)
              HudhudSummaryRow(
                label: 'Split over $count AWBs',
                value: splitFee(fee, count).map(formatEtb).join(' / '),
                muted: true,
              ),
            const Divider(),
            HudhudSummaryRow(
              label: 'Total due from customer',
              value: fee != null ? formatEtb(cod + fee) : '—',
              emphasis: true,
            ),
            if (widget.prefill != null && widget.prefill!.netFee > 0)
              HudhudSummaryRow(
                label: 'Express fee (separate)',
                value: formatEtb(widget.prefill!.netFee),
                muted: true,
              ),
            if (_estimateError != null) ...[
              const SizedBox(height: 4),
              Text(
                'Estimate: $_estimateError',
                style: TextStyle(color: p.warning, fontSize: 12),
              ),
            ],
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          HudhudBanner(tone: HudhudTone.danger, text: _error!),
        ],
        const SizedBox(height: 16),
        HudhudPrimaryButton(
          label: count > 1 ? 'Send $count AWBs together' : 'Send request',
          busy: _submitting,
          onPressed: _notServed ? null : _submit,
        ),
      ],
    );
  }

  Widget _coverageBanner() {
    final c = widget.coverage;
    if (c == null) {
      return HudhudBanner(
        tone: HudhudTone.warning,
        text: widget.coverageError != null
            ? 'Could not check coverage: ${widget.coverageError}'
            : 'Coverage unknown for this branch.',
      );
    }
    if (!c.deliverable) {
      return HudhudBanner(
        tone: HudhudTone.danger,
        title: 'Not available',
        text: c.message ?? "HudHud Delivery does not serve this branch's city yet.",
      );
    }
    return HudhudBanner(
      tone: HudhudTone.success,
      text: c.message ?? 'HudHud Delivery available for this location',
    );
  }

  Widget _linkStatus(AppPalette p) {
    if (_resolving) {
      return Row(children: [
        const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 8),
        Text('Reading the link…', style: TextStyle(color: p.textSecondary, fontSize: 12)),
      ]);
    }
    if (_coords != null) {
      return Row(children: [
        Icon(Icons.check_circle, color: p.success, size: 16),
        const SizedBox(width: 6),
        Text('Pinned at $_coords', style: TextStyle(color: p.success, fontSize: 12)),
      ]);
    }
    if (_linkError != null) {
      return Text(_linkError!, style: TextStyle(color: p.danger, fontSize: 12));
    }
    return Text(
      'Long-press the exact spot in Google Maps, share, and paste the link here.',
      style: TextStyle(color: p.textSecondary, fontSize: 12),
    );
  }

  Widget _pickupStatus(AppPalette p) {
    final String text;
    if (_locating) {
      text = 'Pickup: reading this phone\'s location…';
    } else if (_pickup?.position != null) {
      text = 'Pickup: this phone\'s location (${_pickup!.position})';
    } else {
      text = 'Pickup: branch address (${_pickup?.note ?? 'no phone location'})';
    }
    return Row(children: [
      Icon(Icons.storefront_outlined, color: p.textSecondary, size: 16),
      const SizedBox(width: 6),
      Expanded(
        child: Text(text, style: TextStyle(color: p.textSecondary, fontSize: 12)),
      ),
    ]);
  }

  Widget _label(String text, AppPalette p) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary),
        ),
      );

  InputDecoration _input(AppPalette p, String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: p.surfaceMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      );
}
