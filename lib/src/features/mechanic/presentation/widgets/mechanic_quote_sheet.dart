import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';

/// Bottom sheet allowing the assigned mechanic to build and submit an itemized
/// quotation, preloaded with optional `standard_rate_cards` guidance.
class MechanicQuoteSheet extends StatefulWidget {
  final String requestId;
  final String? faultType;
  final String? vehicleType;
  final VoidCallback onQuotationSent;
  final SupabaseService? supabaseService;

  const MechanicQuoteSheet({
    super.key,
    required this.requestId,
    this.faultType,
    this.vehicleType,
    required this.onQuotationSent,
    this.supabaseService,
  });

  @override
  State<MechanicQuoteSheet> createState() => _MechanicQuoteSheetState();
}

class _MechanicQuoteSheetState extends State<MechanicQuoteSheet> {
  final _diagController = TextEditingController(text: '300');
  final _laborController = TextEditingController(text: '500');
  final _partsController = TextEditingController(text: '0');
  final _itemDescController = TextEditingController(text: 'Inspection & roadside service');

  late final SupabaseService _db =
      widget.supabaseService ?? SupabaseService();
  bool _isSubmitting = false;
  Map<String, dynamic>? _rateCard;

  @override
  void initState() {
    super.initState();
    _diagController.addListener(_onChanged);
    _laborController.addListener(_onChanged);
    _partsController.addListener(_onChanged);
    _loadRateCardGuidance();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRateCardGuidance() async {
    final fault = widget.faultType;
    final vehicle = widget.vehicleType;
    if (fault == null || vehicle == null) return;
    final card = await _db.getStandardRateCard(
      faultType: fault,
      vehicleType: vehicle,
    );
    if (!mounted || card == null) return;
    setState(() {
      _rateCard = card;
      final baseDiag = (card['base_diagnostic_fee'] as num?)?.toDouble();
      if (baseDiag != null && baseDiag > 0) {
        _diagController.text = baseDiag.toStringAsFixed(0);
      }
    });
  }

  double get _totalAmount {
    final d = double.tryParse(_diagController.text) ?? 0;
    final l = double.tryParse(_laborController.text) ?? 0;
    final p = double.tryParse(_partsController.text) ?? 0;
    return d + l + p;
  }

  @override
  void dispose() {
    _diagController.dispose();
    _laborController.dispose();
    _partsController.dispose();
    _itemDescController.dispose();
    super.dispose();
  }

  Future<void> _submitQuote() async {
    final diag = double.tryParse(_diagController.text) ?? -1;
    final labor = double.tryParse(_laborController.text) ?? -1;
    final parts = double.tryParse(_partsController.text) ?? -1;
    if (diag < 0 || labor < 0 || parts < 0 || (diag + labor + parts) <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter valid non-negative fees with total above 0 BDT.'),
          backgroundColor: AppColors.crimsonHover,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await _db.submitQuotation(
        requestId: widget.requestId,
        diagnosticFee: diag,
        laborFee: labor,
        partsFee: parts,
        lineItems: {
          'description': _itemDescController.text.trim(),
          'parts_bdt': parts,
          'labor_bdt': labor,
          'diagnostic_bdt': diag,
        },
      );
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
      widget.onQuotationSent();
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send quote: ${ErrorFormatter.format(e)}'),
            backgroundColor: AppColors.crimsonHover,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseDiag = (_rateCard?['base_diagnostic_fee'] as num?)?.toDouble();
    final maxDiag = (_rateCard?['max_diagnostic_fee'] as num?)?.toDouble();
    final currency = _rateCard?['currency']?.toString() ?? 'BDT';

    return Container(
      padding: EdgeInsets.only(
        top: 20,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'CREATE SERVICE QUOTATION',
                  style: TextStyle(
                    color: AppColors.caliperCrimson,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.0,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            if (baseDiag != null && maxDiag != null) ...[
              const SizedBox(height: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.emeraldLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.emeraldBorder),
                ),
                child: Text(
                  'Diagnostic guidance: ৳${baseDiag.toStringAsFixed(0)} – ৳${maxDiag.toStringAsFixed(0)} ($currency)',
                  style: const TextStyle(
                    color: AppColors.emeraldDark,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            _buildField('Diagnostic Inspection Fee (BDT)', _diagController),
            const SizedBox(height: 10),
            _buildField('Labor & Repair Fee (BDT)', _laborController),
            const SizedBox(height: 10),
            _buildField('Replacement Parts Cost (BDT)', _partsController),
            const SizedBox(height: 10),
            _buildField(
              'Parts Description & Notes',
              _itemDescController,
              isNumber: false,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceTint,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total Payable (BDT):',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '৳ ${_totalAmount.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: AppColors.caliperCrimson,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isSubmitting ? null : _submitQuote,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.caliperCrimson,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'SEND QUOTATION TO MOTORIST',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller, {
    bool isNumber = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.slateMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: isNumber ? TextInputType.number : TextInputType.text,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.surfaceTint,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AppColors.slateBorder),
            ),
          ),
        ),
      ],
    );
  }
}
