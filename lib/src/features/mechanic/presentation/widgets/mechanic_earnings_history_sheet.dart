import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';

/// Pure summary metrics derived from mechanic `service_requests` rows joined
/// with `quotations` and `transactions`.
class MechanicEarningsSummary {
  final double totalEarned;
  final double pendingAmount;
  final int completedCount;
  final int settledCount;

  const MechanicEarningsSummary({
    required this.totalEarned,
    required this.pendingAmount,
    required this.completedCount,
    required this.settledCount,
  });

  static MechanicEarningsSummary fromHistory(List<Map<String, dynamic>> rows) {
    double earned = 0;
    double pending = 0;
    int completed = 0;
    int settled = 0;

    for (final row in rows) {
      final reqStatus = (row['status']?.toString() ?? '').toLowerCase();
      if (reqStatus == 'completed') {
        completed++;
      }

      final tx = _firstMap(row['transactions']);
      final quote = _firstMap(row['quotations']);
      final txStatus = (tx?['status']?.toString() ?? '').toLowerCase();
      final txAmount = (tx?['amount'] as num?)?.toDouble();
      final quoteAmount = (quote?['total_amount'] as num?)?.toDouble();

      final isSettledTx = txStatus == 'completed' ||
          txStatus == 'paid' ||
          txStatus == 'valid';
      if (isSettledTx && txAmount != null) {
        earned += txAmount;
        settled++;
      } else if (reqStatus == 'completed' || reqStatus == 'servicing') {
        final fallbackAmount = txAmount ?? quoteAmount ?? 0.0;
        pending += fallbackAmount;
      }
    }

    return MechanicEarningsSummary(
      totalEarned: earned,
      pendingAmount: pending,
      completedCount: completed,
      settledCount: settled,
    );
  }

  static Map<String, dynamic>? _firstMap(dynamic value) {
    if (value is List && value.isNotEmpty && value.first is Map) {
      return Map<String, dynamic>.from(value.first as Map);
    }
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return null;
  }
}

/// Modal bottom sheet displaying settled earnings and chronological
/// service history for the authenticated mechanic.
class MechanicEarningsHistorySheet extends StatelessWidget {
  final List<Map<String, dynamic>> history;

  const MechanicEarningsHistorySheet({
    super.key,
    required this.history,
  });

  @override
  Widget build(BuildContext context) {
    final summary = MechanicEarningsSummary.fromHistory(history);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: const BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Earnings & Service History',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: AppColors.slateMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.slateBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildMetric(
                    'Settled Earnings',
                    '৳${summary.totalEarned.toStringAsFixed(0)}',
                    AppColors.emeraldDark,
                  ),
                ),
                Expanded(
                  child: _buildMetric(
                    'Pending Settlement',
                    '৳${summary.pendingAmount.toStringAsFixed(0)}',
                    AppColors.amberDark,
                  ),
                ),
                Expanded(
                  child: _buildMetric(
                    'Completed',
                    '${summary.completedCount}',
                    AppColors.chassisText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: history.isEmpty
                ? const Center(
                    child: Text(
                      'No past service requests recorded yet.',
                      style: TextStyle(color: AppColors.slateMuted),
                    ),
                  )
                : ListView.separated(
                    itemCount: history.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = history[index];
                      final quote = MechanicEarningsSummary._firstMap(
                        item['quotations'],
                      );
                      final tx = MechanicEarningsSummary._firstMap(
                        item['transactions'],
                      );
                      final amount = (tx?['amount'] as num?)?.toDouble() ??
                          (quote?['total_amount'] as num?)?.toDouble() ??
                          0.0;
                      final status =
                          (item['status']?.toString() ?? 'unknown').toUpperCase();
                      final payStatus = tx?['status']?.toString() ?? 'unpaid';
                      final payMethod = tx?['payment_method']?.toString() ?? '';
                      final fault =
                          item['fault_type']?.toString() ?? 'Roadside Rescue';
                      final code =
                          item['request_code']?.toString() ?? 'RDX-JOB';
                      final motorist =
                          item['motorist_name']?.toString() ?? 'Motorist';

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.slateBorder),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$fault ($code)',
                                    style: const TextStyle(
                                      color: AppColors.chassisText,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '$motorist • $status${payMethod.isNotEmpty ? ' • $payMethod' : ''}',
                                    style: const TextStyle(
                                      color: AppColors.slateMuted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '৳${amount.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    color: AppColors.chassisText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  payStatus.toUpperCase(),
                                  style: TextStyle(
                                    color: payStatus == 'completed' ||
                                            payStatus == 'paid' ||
                                            payStatus == 'valid'
                                        ? AppColors.emeraldDark
                                        : AppColors.amberDark,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetric(String label, String value, Color valueColor) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: 16,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.slateMuted,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
