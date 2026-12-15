import 'package:supabase_flutter/supabase_flutter.dart';
import '../network/supabase_service.dart';

typedef EdgeFunctionInvoker = Future<({int status, dynamic data})> Function(
  String functionName,
  Map<String, dynamic> body,
);

/// Validated authenticated Motorist billing details sent to `aamarpay-init`.
/// Never substitutes fake placeholder values.
class AamarPayCustomerInfo {
  final String fullName;
  final String email;
  final String phone;

  static const Set<String> _placeholderNames = {
    'roadside motorist',
    'guest motorist',
    'unknown',
  };
  static const Set<String> _placeholderPhones = {
    '+8801700000000',
    '01700000000',
    '8801700000000',
  };
  static final RegExp _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  const AamarPayCustomerInfo({
    required this.fullName,
    required this.email,
    required this.phone,
  });

  String get normalizedName => fullName.trim();
  String get normalizedEmail => email.trim();
  String get normalizedPhone => phone.trim();

  List<String> get missingFields {
    final missing = <String>[];
    if (normalizedName.length < 2 ||
        _placeholderNames.contains(normalizedName.toLowerCase())) {
      missing.add('full_name');
    }
    if (!_emailRegex.hasMatch(normalizedEmail)) {
      missing.add('email');
    }
    final cleanedPhone = normalizedPhone.replaceAll(RegExp(r'[\s()-]'), '');
    final digits = cleanedPhone.replaceAll(RegExp(r'\D'), '');
    if (_placeholderPhones.contains(cleanedPhone) ||
        digits.length < 10 ||
        digits.length > 15) {
      missing.add('phone');
    }
    return missing;
  }

  bool get isComplete => missingFields.isEmpty;

  String get missingSummary {
    final labels = missingFields.map((f) {
      switch (f) {
        case 'full_name':
          return 'full name';
        case 'email':
          return 'valid email address';
        case 'phone':
          return 'valid phone number';
        default:
          return f;
      }
    }).toList();
    return labels.join(', ');
  }
}

class AamarPaySessionResult {
  final bool isSuccess;
  final String? paymentUrl;
  final String transactionId;
  final String gatewayTransactionId;
  final String? errorMessage;
  final List<String> missingFields;

  const AamarPaySessionResult({
    required this.isSuccess,
    this.paymentUrl,
    required this.transactionId,
    required this.gatewayTransactionId,
    this.errorMessage,
    this.missingFields = const [],
  });

  factory AamarPaySessionResult.success({
    required String paymentUrl,
    required String transactionId,
    required String gatewayTransactionId,
  }) {
    return AamarPaySessionResult(
      isSuccess: true,
      paymentUrl: paymentUrl,
      transactionId: transactionId,
      gatewayTransactionId: gatewayTransactionId,
    );
  }

  factory AamarPaySessionResult.failure({
    String transactionId = '',
    String gatewayTransactionId = '',
    required String message,
    List<String> missingFields = const [],
  }) {
    return AamarPaySessionResult(
      isSuccess: false,
      transactionId: transactionId,
      gatewayTransactionId: gatewayTransactionId,
      errorMessage: message,
      missingFields: missingFields,
    );
  }
}

class AamarPayVerificationResult {
  final bool isCompleted;
  final bool isPending;
  final bool isFailed;
  final bool idempotent;
  final String transactionId;
  final String gatewayTransactionId;
  final String? message;

  const AamarPayVerificationResult({
    required this.isCompleted,
    required this.isPending,
    required this.isFailed,
    this.idempotent = false,
    required this.transactionId,
    required this.gatewayTransactionId,
    this.message,
  });

  factory AamarPayVerificationResult.completed({
    required String transactionId,
    required String gatewayTransactionId,
    bool idempotent = false,
  }) {
    return AamarPayVerificationResult(
      isCompleted: true,
      isPending: false,
      isFailed: false,
      idempotent: idempotent,
      transactionId: transactionId,
      gatewayTransactionId: gatewayTransactionId,
    );
  }

  factory AamarPayVerificationResult.pending({
    required String transactionId,
    required String gatewayTransactionId,
    String? message,
  }) {
    return AamarPayVerificationResult(
      isCompleted: false,
      isPending: true,
      isFailed: false,
      transactionId: transactionId,
      gatewayTransactionId: gatewayTransactionId,
      message: message ?? 'Payment is awaiting server verification.',
    );
  }

  factory AamarPayVerificationResult.failed({
    String transactionId = '',
    required String gatewayTransactionId,
    required String message,
  }) {
    return AamarPayVerificationResult(
      isCompleted: false,
      isPending: false,
      isFailed: true,
      transactionId: transactionId,
      gatewayTransactionId: gatewayTransactionId,
      message: message,
    );
  }
}

/// Orchestrates aamarPay checkout initiation (`aamarpay-init`) and authoritative
/// server-side verification (`aamarpay-verify`). Credentials stay strictly on the
/// server in Supabase Edge Function secrets.
class AamarPayService {
  final SupabaseService? _injectedService;
  final EdgeFunctionInvoker? _invoker;

  AamarPayService({
    SupabaseService? supabaseService,
    this._invoker,
  }) : _injectedService = supabaseService;

  SupabaseService get _supabaseService => _injectedService ?? SupabaseService();

  Future<({int status, dynamic data})> _invoke(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    if (_invoker != null) {
      return await _invoker(functionName, body);
    }
    final response = await _supabaseService.client.functions.invoke(
      functionName,
      body: body,
    );
    return (status: response.status, data: response.data);
  }

  bool _isHttpsUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null && uri.scheme.toLowerCase() == 'https' && uri.host.isNotEmpty;
  }

  Map<String, dynamic>? _asMap(dynamic data) {
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  List<String> _extractMissingFields(Map<String, dynamic>? map) {
    final raw = map?['missing_fields'];
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return const [];
  }

  Future<AamarPaySessionResult> initiateSession({
    required String requestId,
    required AamarPayCustomerInfo customer,
    String? quotationId,
    String paymentMethod = 'aamarPay-Online',
  }) async {
    if (!customer.isComplete) {
      return AamarPaySessionResult.failure(
        message:
            'Please provide your ${customer.missingSummary} before continuing with aamarPay.',
        missingFields: customer.missingFields,
      );
    }

    try {
      final response = await _invoke('aamarpay-init', {
        'request_id': requestId,
        if (quotationId != null && quotationId.isNotEmpty)
          'quotation_id': quotationId,
        'payment_method': paymentMethod,
        'customer_name': customer.normalizedName,
        'customer_email': customer.normalizedEmail,
        'customer_phone': customer.normalizedPhone,
      });

      final data = _asMap(response.data);
      if (response.status == 200 && data != null) {
        final paymentUrl = data['payment_url']?.toString().trim() ?? '';
        final txId = data['transaction_id']?.toString() ?? '';
        final gatewayTranId = data['gateway_transaction_id']?.toString() ?? '';
        if (_isHttpsUrl(paymentUrl) && gatewayTranId.isNotEmpty) {
          return AamarPaySessionResult.success(
            paymentUrl: paymentUrl,
            transactionId: txId,
            gatewayTransactionId: gatewayTranId,
          );
        }
        return AamarPaySessionResult.failure(
          message: 'aamarPay returned an invalid checkout URL.',
        );
      }

      final errorMsg = data?['error']?.toString() ??
          'aamarPay gateway returned HTTP ${response.status}.';
      return AamarPaySessionResult.failure(
        message: errorMsg,
        missingFields: _extractMissingFields(data),
      );
    } on FunctionException catch (e) {
      final details = _asMap(e.details);
      final errorMsg = details?['error']?.toString() ??
          'aamarPay gateway returned HTTP ${e.status}.';
      return AamarPaySessionResult.failure(
        message: errorMsg,
        missingFields: _extractMissingFields(details),
      );
    } catch (e) {
      return AamarPaySessionResult.failure(
        message: 'Could not reach aamarPay payment service: $e',
      );
    }
  }

  /// Confirms payment status strictly via `aamarpay-verify` (server-side `trxcheck`).
  /// Never marks a payment completed from client redirect parameters alone.
  Future<AamarPayVerificationResult> verifyPayment({
    required String requestId,
    required String gatewayTransactionId,
  }) async {
    try {
      final response = await _invoke('aamarpay-verify', {
        'request_id': requestId,
        'gateway_transaction_id': gatewayTransactionId,
      });

      final data = _asMap(response.data);
      final status = data?['status']?.toString().toLowerCase() ?? '';
      final txId = data?['transaction_id']?.toString() ?? '';
      final returnedTranId =
          data?['gateway_transaction_id']?.toString() ?? gatewayTransactionId;

      if (response.status == 200 &&
          data?['ok'] == true &&
          status == 'completed') {
        return AamarPayVerificationResult.completed(
          transactionId: txId,
          gatewayTransactionId: returnedTranId,
          idempotent: data?['idempotent'] == true,
        );
      }

      if (response.status == 202 || status == 'pending') {
        return AamarPayVerificationResult.pending(
          transactionId: txId,
          gatewayTransactionId: returnedTranId,
          message: data?['message']?.toString() ?? data?['error']?.toString(),
        );
      }

      return AamarPayVerificationResult.failed(
        transactionId: txId,
        gatewayTransactionId: returnedTranId,
        message: data?['error']?.toString() ??
            data?['message']?.toString() ??
            'Payment could not be verified with aamarPay.',
      );
    } on FunctionException catch (e) {
      final details = _asMap(e.details);
      final isTransient = e.status == 502 || e.status == 504 || details?['status'] == 'pending';
      final msg = details?['error']?.toString() ??
          'aamarPay verification returned HTTP ${e.status}.';
      if (isTransient) {
        return AamarPayVerificationResult.pending(
          transactionId: '',
          gatewayTransactionId: gatewayTransactionId,
          message: msg,
        );
      }
      return AamarPayVerificationResult.failed(
        gatewayTransactionId: gatewayTransactionId,
        message: msg,
      );
    } catch (e) {
      return AamarPayVerificationResult.pending(
        transactionId: '',
        gatewayTransactionId: gatewayTransactionId,
        message: 'Could not confirm payment yet: $e',
      );
    }
  }
}
