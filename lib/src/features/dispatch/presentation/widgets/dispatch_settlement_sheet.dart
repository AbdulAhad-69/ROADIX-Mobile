import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../core/services/aamarpay_service.dart';
import '../../../../core/services/sslcommerz_service.dart';
import '../../../../shared/widgets/brand_logo.dart';
import '../screens/sslcommerz_checkout_screen.dart';

/// Itemized digital invoice and payment settlement sheet.
/// aamarPay is the primary online gateway; SSLCommerz options remain available
/// as a legacy fallback until live aamarPay sandbox E2E passes.
class DispatchSettlementSheet extends StatefulWidget {
  final String requestId;
  final String requestCode;
  final Map<String, dynamic>? quotation;
  final String vehicleType;
  final String licensePlate;
  final Map<String, dynamic>? assignedMechanic;
  final String customerName;
  final String customerPhone;
  final String customerEmail;
  final VoidCallback onCashSettled;
  final VoidCallback onSslcommerzSettled;
  final VoidCallback? onAamarPaySettled;
  final VoidCallback onPendingIpn;
  final AamarPayService? aamarPayService;

  const DispatchSettlementSheet({
    super.key,
    required this.requestId,
    required this.requestCode,
    required this.quotation,
    required this.vehicleType,
    required this.licensePlate,
    required this.assignedMechanic,
    required this.customerName,
    required this.customerPhone,
    this.customerEmail = '',
    required this.onCashSettled,
    required this.onSslcommerzSettled,
    this.onAamarPaySettled,
    required this.onPendingIpn,
    this.aamarPayService,
  });

  @override
  State<DispatchSettlementSheet> createState() =>
      _DispatchSettlementSheetState();
}

class _DispatchSettlementSheetState extends State<DispatchSettlementSheet> {
  static const String _aamarPayMethod = 'aamarPay-Online';
  static const String _cashMethod = 'Cash Settlement';

  final SupabaseService _supabaseService = SupabaseService();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _phoneController;
  String _selectedMethod = _aamarPayMethod;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.customerName.trim());
    _emailController = TextEditingController(text: widget.customerEmail.trim());
    _phoneController = TextEditingController(text: widget.customerPhone.trim());
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  AamarPayCustomerInfo get _currentCustomerInfo => AamarPayCustomerInfo(
        fullName: _nameController.text,
        email: _emailController.text,
        phone: _phoneController.text,
      );

  @override
  Widget build(BuildContext context) {
    final quoteSource = widget.quotation;
    final diag = (quoteSource?['diagnostic_fee'] as num?)?.toDouble() ?? 0.0;
    final labor = (quoteSource?['labor_fee'] as num?)?.toDouble() ?? 0.0;
    final parts = (quoteSource?['parts_fee'] as num?)?.toDouble() ?? 0.0;
    final total = (quoteSource?['total_amount'] as num?)?.toDouble() ??
        (diag + labor + parts);
    final lineItems = quoteSource?['line_items'] as Map<String, dynamic>? ?? {};
    final desc = lineItems['description'] as String? ??
        'Vehicle roadside breakdown recovery';
    final quotationId = quoteSource?['id'] as String? ?? '';
    final invoiceRef = 'INV-${widget.requestCode}';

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
              Text(
                invoiceRef,
                style: const TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (_selectedMethod.contains('bKash'))
                const BrandLogo(brand: 'bkash', size: 22)
              else if (_selectedMethod.contains('Nagad'))
                const BrandLogo(brand: 'nagad', size: 22),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceTint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.slateBorder),
            ),
            child: Column(
              children: [
                _infoRow(
                  'Vehicle',
                  '${widget.vehicleType} (${widget.licensePlate})',
                ),
                const SizedBox(height: 4),
                _infoRow(
                  'Specialist',
                  '${widget.assignedMechanic?['full_name'] ?? 'Technician'} • ${widget.assignedMechanic?['workshop_name'] ?? 'Workshop'}',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Itemized Breakdown',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: AppColors.chassisText,
            ),
          ),
          const SizedBox(height: 8),
          _infoRow('Callout & Diagnostic Fee', '৳ ${diag.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _infoRow('Labor & Repair Service', '৳ ${labor.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _infoRow('Parts & Consumables ($desc)', '৳ ${parts.toStringAsFixed(2)}'),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Settled Amount',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
              ),
              Text(
                '৳ ${total.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: AppColors.caliperCrimson,
                  fontWeight: FontWeight.w900,
                  fontSize: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Text(
            'Select Payment Option:',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              'aamarPay-Online',
              'Cash Settlement',
            ].map(_buildMethodChip).toList(),
          ),
          const SizedBox(height: 10),
          const Text(
            'Legacy fallback (SSLCommerz):',
            style: TextStyle(
              color: AppColors.slateMuted,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              'SSLCommerz-bKash',
              'SSLCommerz-Nagad',
              'SSLCommerz-Card',
            ].map(_buildMethodChip).toList(),
          ),
          if (_selectedMethod == _aamarPayMethod) _buildCustomerDetailsSection(),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: _isProcessing
                  ? null
                  : () => _submitPayment(
                        total: total,
                        quotationId: quotationId,
                        invoiceRef: invoiceRef,
                      ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.emeraldDark,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isProcessing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : Text(
                      _selectedMethod == _cashMethod
                          ? 'CONFIRM CASH ৳ ${total.toStringAsFixed(0)}'
                          : _selectedMethod == _aamarPayMethod
                              ? 'PAY ৳ ${total.toStringAsFixed(0)} VIA AAMARPAY'
                              : 'PAY ৳ ${total.toStringAsFixed(0)} VIA SSLCOMMERZ',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMethodChip(String method) {
    final isSelected = _selectedMethod == method;
    final displayLabel = method == _aamarPayMethod
        ? 'aamarPay'
        : method.replaceAll('SSLCommerz-', '');
    final Widget iconWidget;
    if (method == _aamarPayMethod) {
      iconWidget = const Icon(
        Icons.verified_user_outlined,
        size: 18,
        color: Color(0xFF0F766E),
      );
    } else if (method.contains('bKash')) {
      iconWidget = const BrandLogo(brand: 'bkash', size: 18);
    } else if (method.contains('Nagad')) {
      iconWidget = const BrandLogo(brand: 'nagad', size: 18);
    } else if (method.contains('Card')) {
      iconWidget = const Icon(
        Icons.credit_card,
        size: 18,
        color: Color(0xFF1E40AF),
      );
    } else {
      iconWidget = const Icon(
        Icons.payments_outlined,
        size: 18,
        color: AppColors.emeraldDark,
      );
    }

    final isBkash = method.contains('bKash');
    final isAamarPay = method == _aamarPayMethod;
    return ChoiceChip(
      avatar: iconWidget,
      label: Text(
        displayLabel,
        style: TextStyle(
          color: isSelected ? Colors.white : AppColors.chassisText,
          fontWeight: FontWeight.bold,
          fontSize: 11.5,
        ),
      ),
      selected: isSelected,
      selectedColor: isAamarPay
          ? const Color(0xFF0F766E)
          : (isBkash ? AppColors.bkashPink : AppColors.caliperCrimson),
      backgroundColor: AppColors.cardWhite,
      side: BorderSide(
        color: isSelected
            ? (isAamarPay
                ? const Color(0xFF0F766E)
                : (isBkash ? AppColors.bkashCrimson : AppColors.caliperCrimson))
            : AppColors.slateBorder,
        width: 1.2,
      ),
      onSelected: (val) {
        if (val) setState(() => _selectedMethod = method);
      },
    );
  }

  Widget _buildCustomerDetailsSection() {
    final customer = _currentCustomerInfo;
    if (customer.isComplete) {
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.surfaceTint,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.slateBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _infoRow('Billing Name', customer.normalizedName),
            const SizedBox(height: 4),
            _infoRow('Billing Email', customer.normalizedEmail),
            const SizedBox(height: 4),
            _infoRow('Billing Phone', customer.normalizedPhone),
          ],
        ),
      );
    }

    final missing = customer.missingFields;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Complete your ${customer.missingSummary} for aamarPay checkout:',
            style: const TextStyle(
              color: Color(0xFF9A3412),
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (missing.contains('full_name')) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Full Name',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (missing.contains('email')) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email Address',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (missing.contains('phone')) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone Number',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _submitPayment({
    required double total,
    required String quotationId,
    required String invoiceRef,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _isProcessing = true);

    try {
      if (_selectedMethod == _cashMethod) {
        final cashRes = await _supabaseService.confirmCashSettlement(
          requestId: widget.requestId,
          quotationId: quotationId.isEmpty ? null : quotationId,
        );
        if (cashRes['status'] != 'completed') {
          throw StateError('Cash settlement did not confirm.');
        }
        if (mounted) navigator.pop();
        widget.onCashSettled();
        return;
      }

      if (_selectedMethod == _aamarPayMethod) {
        await _submitAamarPayPayment(
          total: total,
          quotationId: quotationId,
          navigator: navigator,
          messenger: messenger,
        );
        return;
      }

      final sslService = SSLCommerzService();
      final sessionResult = await sslService.initiateSession(
        requestId: widget.requestId,
        amount: total,
        customerName: widget.customerName,
        customerPhone: widget.customerPhone,
      );

      if (!sessionResult.isSuccess ||
          sessionResult.gatewayPageUrl == null ||
          sessionResult.gatewayPageUrl!.isEmpty) {
        throw StateError(
          sessionResult.errorMessage ??
              'Unable to initiate SSLCommerz checkout session.',
        );
      }

      final checkoutResult = await navigator.push<SslcommerzCheckoutResult>(
        MaterialPageRoute(
          builder: (_) => SslcommerzCheckoutScreen(
            gatewayPageUrl: sessionResult.gatewayPageUrl!,
            transactionId: sessionResult.transactionId,
            amount: total,
          ),
        ),
      );

      if (checkoutResult == null ||
          checkoutResult.outcome == SslcommerzOutcome.cancelled) {
        if (mounted) {
          setState(() => _isProcessing = false);
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Checkout cancelled before completion.'),
            ),
          );
        }
        return;
      }

      if (checkoutResult.outcome == SslcommerzOutcome.failed) {
        throw StateError(
          checkoutResult.message ?? 'SSLCommerz transaction failed.',
        );
      }

      Map<String, dynamic>? settledTx;
      for (int attempt = 0; attempt < 3; attempt++) {
        final res = await sslService.recordSettlement(
          requestId: widget.requestId,
          quotationId: quotationId,
          amount: total,
          paymentMethod: _selectedMethod,
          gatewayTransactionId: sessionResult.transactionId,
          additionalMetadata: {
            'invoice_ref': invoiceRef,
            'session_key': sessionResult.sessionKey ?? '',
            if (checkoutResult.valId != null) 'val_id': checkoutResult.valId,
          },
        );
        if (res['status'] == 'completed') {
          settledTx = res;
          break;
        }
        await Future.delayed(const Duration(seconds: 1));
      }

      if (mounted) navigator.pop();
      if (settledTx == null || settledTx['status'] != 'completed') {
        widget.onPendingIpn();
      } else {
        widget.onSslcommerzSettled();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        messenger.showSnackBar(
          SnackBar(
            content: Text(ErrorFormatter.format(e)),
            backgroundColor: AppColors.crimsonHover,
          ),
        );
      }
    }
  }

  Future<void> _submitAamarPayPayment({
    required double total,
    required String quotationId,
    required NavigatorState navigator,
    required ScaffoldMessengerState messenger,
  }) async {
    final customer = _currentCustomerInfo;
    if (!customer.isComplete) {
      throw StateError(
        'Please complete your ${customer.missingSummary} before continuing with aamarPay.',
      );
    }

    final service = widget.aamarPayService ?? AamarPayService();
    final sessionResult = await service.initiateSession(
      requestId: widget.requestId,
      quotationId: quotationId.isEmpty ? null : quotationId,
      customer: customer,
    );

    if (!sessionResult.isSuccess ||
        sessionResult.paymentUrl == null ||
        sessionResult.paymentUrl!.isEmpty) {
      throw StateError(
        sessionResult.errorMessage ??
            'Unable to initiate aamarPay checkout session.',
      );
    }

    final checkoutResult = await navigator.push<SslcommerzCheckoutResult>(
      MaterialPageRoute(
        builder: (_) => SslcommerzCheckoutScreen(
          gatewayLabel: 'aamarPay',
          gatewayPageUrl: sessionResult.paymentUrl!,
          transactionId: sessionResult.gatewayTransactionId,
          amount: total,
        ),
      ),
    );

    if (checkoutResult == null ||
        checkoutResult.outcome == SslcommerzOutcome.cancelled) {
      if (mounted) {
        setState(() => _isProcessing = false);
        messenger.showSnackBar(
          const SnackBar(
            content: Text('aamarPay checkout cancelled before completion.'),
          ),
        );
      }
      return;
    }

    if (checkoutResult.outcome == SslcommerzOutcome.failed) {
      throw StateError(
        checkoutResult.message ?? 'aamarPay transaction failed.',
      );
    }

    // Never trust redirect parameters alone — always confirm via `aamarpay-verify`.
    AamarPayVerificationResult? finalResult;
    for (int attempt = 0; attempt < 3; attempt++) {
      final res = await service.verifyPayment(
        requestId: widget.requestId,
        gatewayTransactionId: sessionResult.gatewayTransactionId,
      );
      finalResult = res;
      if (res.isCompleted || res.isFailed) {
        break;
      }
      if (attempt < 2) {
        await Future.delayed(const Duration(seconds: 1));
      }
    }

    if (finalResult != null && finalResult.isFailed) {
      throw StateError(
        finalResult.message ?? 'aamarPay payment verification failed.',
      );
    }

    if (mounted) navigator.pop();
    if (finalResult != null && finalResult.isCompleted) {
      (widget.onAamarPaySettled ?? widget.onSslcommerzSettled)();
    } else {
      widget.onPendingIpn();
    }
  }

  Widget _infoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 11.5),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: const TextStyle(
              color: AppColors.chassisText,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
      ],
    );
  }
}
