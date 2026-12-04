import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';

/// Modal bottom sheet allowing the motorist to inspect and accept/reject a technician quote.
class DispatchQuotationSheet extends StatefulWidget {
  final Map<String, dynamic> quotation;
  final Future<void> Function(String quoteId) onReject;
  final Future<void> Function(String quoteId) onApprove;

  const DispatchQuotationSheet({
    super.key,
    required this.quotation,
    required this.onReject,
    required this.onApprove,
  });

  @override
  State<DispatchQuotationSheet> createState() => _DispatchQuotationSheetState();
}

class _DispatchQuotationSheetState extends State<DispatchQuotationSheet> {
  bool _isSubmitting = false;

  @override
  Widget build(BuildContext context) {
    final quoteId = widget.quotation['id'] as String;
    final diag = (widget.quotation['diagnostic_fee'] as num?)?.toDouble() ?? 0;
    final labor = (widget.quotation['labor_fee'] as num?)?.toDouble() ?? 0;
    final parts = (widget.quotation['parts_fee'] as num?)?.toDouble() ?? 0;
    final total = (widget.quotation['total_amount'] as num?)?.toDouble() ??
        (diag + labor + parts);
    final lineItems =
        widget.quotation['line_items'] as Map<String, dynamic>? ?? {};
    final desc =
        lineItems['description'] as String? ?? 'Vehicle roadside repairs';

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'TECHNICIAN QUOTATION',
                style: TextStyle(
                  color: AppColors.caliperCrimson,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.crimsonLight,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'PENDING APPROVAL',
                  style: TextStyle(
                    color: AppColors.caliperCrimson,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            desc,
            style: const TextStyle(
              color: AppColors.chassisText,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          _feeRow('Diagnostic Inspection', '৳ ${diag.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _feeRow('Labor & Repair Fee', '৳ ${labor.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _feeRow('Replacement Parts', '৳ ${parts.toStringAsFixed(2)}'),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Estimate',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
              ),
              Text(
                '৳ ${total.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: AppColors.caliperCrimson,
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () async {
                          setState(() => _isSubmitting = true);
                          try {
                            await widget.onReject(quoteId);
                          } finally {
                            if (mounted) setState(() => _isSubmitting = false);
                          }
                        },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.caliperCrimson),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'REJECT',
                    style: TextStyle(
                      color: AppColors.caliperCrimson,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () async {
                          setState(() => _isSubmitting = true);
                          try {
                            await widget.onApprove(quoteId);
                          } finally {
                            if (mounted) setState(() => _isSubmitting = false);
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.emeraldDark,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'APPROVE & START',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _feeRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 12),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.chassisText,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
