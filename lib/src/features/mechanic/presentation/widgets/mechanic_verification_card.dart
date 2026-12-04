import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';

/// Displays real KYC verification status and allows mechanics to submit
/// NID and Trade License numbers for administrator review.
class MechanicVerificationCard extends StatefulWidget {
  final Map<String, dynamic>? verificationRecord;
  final Future<void> Function() onSubmitted;

  const MechanicVerificationCard({
    super.key,
    required this.verificationRecord,
    required this.onSubmitted,
  });

  @override
  State<MechanicVerificationCard> createState() =>
      _MechanicVerificationCardState();
}

class _MechanicVerificationCardState extends State<MechanicVerificationCard> {
  final _formKey = GlobalKey<FormState>();
  final _nidController = TextEditingController();
  final _tradeLicenseController = TextEditingController();
  bool _showForm = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _syncFromRecord();
  }

  @override
  void didUpdateWidget(covariant MechanicVerificationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verificationRecord != widget.verificationRecord) {
      _syncFromRecord();
    }
  }

  void _syncFromRecord() {
    final rec = widget.verificationRecord;
    if (rec != null) {
      _nidController.text = rec['nid_number']?.toString() ?? '';
      _tradeLicenseController.text =
          rec['trade_license_number']?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _nidController.dispose();
    _tradeLicenseController.dispose();
    super.dispose();
  }

  Future<void> _submitKyc() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSubmitting = true);
    try {
      await SupabaseService().submitMechanicVerification(
        nidNumber: _nidController.text.trim(),
        tradeLicenseNumber: _tradeLicenseController.text.trim(),
      );
      await widget.onSubmitted();
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _showForm = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Verification documents submitted. An administrator will review your workshop.',
          ),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ErrorFormatter.format(e)),
          backgroundColor: AppColors.crimsonHover,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rec = widget.verificationRecord;
    final status = rec?['status']?.toString();
    final hasSubmitted = rec != null &&
        (rec['nid_number']?.toString().isNotEmpty ?? false) &&
        (rec['trade_license_number']?.toString().isNotEmpty ?? false);
    final isRejected = status == 'rejected';
    final adminNotes = rec?['admin_notes']?.toString() ?? '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isRejected ? AppColors.crimsonLight : AppColors.amberLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isRejected ? AppColors.crimsonBorder : AppColors.amberBorder,
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isRejected ? Icons.error_outline : Icons.gavel_rounded,
                color: isRejected ? AppColors.crimsonHover : AppColors.amberDark,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isRejected
                      ? 'Verification Action Required'
                      : hasSubmitted
                          ? 'Documents Under Admin Review'
                          : 'Workshop Verification Required',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color:
                        isRejected ? AppColors.crimsonHover : AppColors.amberDark,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            isRejected && adminNotes.isNotEmpty
                ? 'Reviewer note: $adminNotes'
                : hasSubmitted
                    ? 'Your NID & Trade License (${rec['trade_license_number']}) are queued for administrator approval. Duty dispatch unlocks automatically once approved.'
                    : 'Submit your National ID (NID) and workshop Trade License for administrator review before toggling On Duty.',
            style: TextStyle(
              color: isRejected ? AppColors.crimsonHover : AppColors.amberDark,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          if (!_showForm)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _showForm = true),
                icon: Icon(
                  hasSubmitted ? Icons.edit_document : Icons.upload_file,
                  size: 16,
                ),
                label: Text(
                  hasSubmitted
                      ? 'Update Verification Documents'
                      : 'Submit NID & Trade License',
                ),
              ),
            )
          else
            Form(
              key: _formKey,
              child: Column(
                children: [
                  TextFormField(
                    controller: _nidController,
                    decoration: const InputDecoration(
                      labelText: 'National ID (NID) Number',
                      hintText: '10–17 digit NID',
                    ),
                    validator: (v) {
                      final trimmed = v?.trim() ?? '';
                      if (trimmed.length < 8) {
                        return 'Enter a valid NID number (min 8 characters)';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _tradeLicenseController,
                    decoration: const InputDecoration(
                      labelText: 'Workshop Trade License Number',
                      hintText: 'e.g. TRAD/DSCC/001234',
                    ),
                    validator: (v) {
                      final trimmed = v?.trim() ?? '';
                      if (trimmed.length < 4) {
                        return 'Enter a valid trade license number';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => setState(() => _showForm = false),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: _isSubmitting ? null : _submitKyc,
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('SUBMIT FOR REVIEW'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
