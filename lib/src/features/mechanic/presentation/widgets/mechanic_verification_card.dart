import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';

/// Displays real KYC verification status derived from `public.mechanic_verifications`,
/// surfaces admin rejection reasons, uploads NID Front, NID Back, and Trade License
/// documents to the private `mechanic-verifications` Storage bucket, and warns
/// verified mechanics before resubmitting.
class MechanicVerificationCard extends StatefulWidget {
  final Map<String, dynamic>? verificationRecord;
  final bool isVerified;
  final Future<void> Function() onSubmitted;
  final SupabaseService? supabaseService;
  final Future<(Uint8List bytes, String ext)?> Function(String docType)?
      pickDocumentOverride;

  const MechanicVerificationCard({
    super.key,
    required this.verificationRecord,
    required this.onSubmitted,
    this.isVerified = false,
    this.supabaseService,
    this.pickDocumentOverride,
  });

  @override
  State<MechanicVerificationCard> createState() =>
      _MechanicVerificationCardState();
}

class _MechanicVerificationCardState extends State<MechanicVerificationCard> {
  final _formKey = GlobalKey<FormState>();
  final _nidController = TextEditingController();
  final _tradeLicenseController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  late final SupabaseService _db =
      widget.supabaseService ?? SupabaseService();

  bool _showForm = false;
  bool _isSubmitting = false;
  String? _uploadingDocType;
  String? _nidFrontPath;
  String? _nidBackPath;
  String? _tradeLicensePath;
  String? _docError;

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
      _nidFrontPath = rec['nid_front_url']?.toString();
      _nidBackPath = rec['nid_back_url']?.toString();
      _tradeLicensePath = rec['trade_license_url']?.toString();
    }
  }

  @override
  void dispose() {
    _nidController.dispose();
    _tradeLicenseController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUploadDocument(String docType) async {
    if (_uploadingDocType != null || _isSubmitting) return;
    setState(() {
      _docError = null;
      _uploadingDocType = docType;
    });

    try {
      Uint8List? bytes;
      String ext = 'jpg';

      if (widget.pickDocumentOverride != null) {
        final picked = await widget.pickDocumentOverride!(docType);
        if (picked != null) {
          bytes = picked.$1;
          ext = picked.$2;
        }
      } else {
        final XFile? file = await _picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 1600,
        );
        if (file != null) {
          bytes = await file.readAsBytes();
          final parts = file.name.split('.');
          if (parts.length > 1) {
            ext = parts.last.toLowerCase();
          }
        }
      }

      if (bytes == null || bytes.isEmpty) return;

      final uploadedPath = await _db.uploadVerificationDocument(
        bytes,
        fileExtension: ext,
        docType: docType,
      );
      if (!mounted) return;
      setState(() {
        switch (docType) {
          case 'nid_front':
            _nidFrontPath = uploadedPath;
          case 'nid_back':
            _nidBackPath = uploadedPath;
          case 'trade_license':
            _tradeLicensePath = uploadedPath;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _docError = ErrorFormatter.format(e));
      }
    } finally {
      if (mounted) {
        setState(() => _uploadingDocType = null);
      }
    }
  }

  Future<void> _previewPrivateDoc(String label, String path) async {
    try {
      final signedUrl = await _db.getSignedVerificationUrl(path);
      if (!mounted) return;
      if (signedUrl == null || signedUrl.isEmpty) {
        setState(() => _docError = 'Private preview unavailable for this file.');
        return;
      }
      if (path.toLowerCase().endsWith('.pdf')) {
        await launchUrl(
          Uri.parse(signedUrl),
          mode: LaunchMode.externalApplication,
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(label),
          content: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              signedUrl,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Unable to render document preview.'),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _docError = ErrorFormatter.format(e));
      }
    }
  }

  Future<void> _submitKyc() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final front = _nidFrontPath?.trim() ?? '';
    final back = _nidBackPath?.trim() ?? '';
    final license = _tradeLicensePath?.trim() ?? '';
    if (front.isEmpty || back.isEmpty || license.isEmpty) {
      setState(() {
        _docError =
            'Please upload NID Front, NID Back, and Trade License documents before submitting.';
      });
      return;
    }

    final rec = widget.verificationRecord;
    final newNid = _nidController.text.trim();
    final newTrade = _tradeLicenseController.text.trim();
    if (rec != null) {
      final oldNid = rec['nid_number']?.toString().trim() ?? '';
      final oldTrade = rec['trade_license_number']?.toString().trim() ?? '';
      final oldFront = rec['nid_front_url']?.toString().trim() ?? '';
      final oldBack = rec['nid_back_url']?.toString().trim() ?? '';
      final oldLicense = rec['trade_license_url']?.toString().trim() ?? '';

      if (oldNid.isNotEmpty &&
          newNid != oldNid &&
          (front == oldFront || back == oldBack)) {
        setState(() {
          _docError =
              'Changing your NID number requires uploading fresh NID Front and NID Back documents.';
        });
        return;
      }
      if (oldTrade.isNotEmpty &&
          newTrade != oldTrade &&
          license == oldLicense) {
        setState(() {
          _docError =
              'Changing your trade license number requires uploading a fresh Trade License document.';
        });
        return;
      }
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _isSubmitting = true;
      _docError = null;
    });
    try {
      await _db.submitMechanicVerification(
        nidNumber: newNid,
        tradeLicenseNumber: newTrade,
        nidFrontUrl: front,
        nidBackUrl: back,
        tradeLicenseUrl: license,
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
            'Verification documents submitted to private storage. An administrator will review your workshop.',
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
    final hasSubmitted = rec != null &&
        (rec['nid_number']?.toString().isNotEmpty ?? false) &&
        (rec['trade_license_number']?.toString().isNotEmpty ?? false);
    final hasVerifiedTimestamp = rec?['verified_at'] != null;
    final hasReviewer = rec?['verified_by'] != null;
    final rejectionReason = rec?['rejection_reason']?.toString().trim() ?? '';
    final isVerified = widget.isVerified || hasVerifiedTimestamp;
    final isRejected = !isVerified &&
        hasSubmitted &&
        (hasReviewer || rejectionReason.isNotEmpty);
    final hasAllDocs = (rec?['nid_front_url']?.toString().isNotEmpty ?? false) &&
        (rec?['nid_back_url']?.toString().isNotEmpty ?? false) &&
        (rec?['trade_license_url']?.toString().isNotEmpty ?? false);

    final Color bgColor = isVerified
        ? AppColors.emeraldLight
        : isRejected
            ? AppColors.crimsonLight
            : AppColors.amberLight;
    final Color borderColor = isVerified
        ? AppColors.emeraldDark
        : isRejected
            ? AppColors.crimsonBorder
            : AppColors.amberBorder;
    final Color fgColor = isVerified
        ? AppColors.emeraldDark
        : isRejected
            ? AppColors.crimsonHover
            : AppColors.amberDark;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isVerified
                    ? Icons.verified_user
                    : isRejected
                        ? Icons.error_outline
                        : Icons.gavel_rounded,
                color: fgColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isVerified
                      ? 'Workshop KYC Verified'
                      : isRejected
                          ? 'Verification Action Required'
                          : hasSubmitted
                              ? 'Documents Under Admin Review'
                              : 'Workshop Verification Required',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            isVerified
                ? 'Your NID and Trade License (${rec?['trade_license_number'] ?? 'Active'}) are verified in private storage. Duty dispatch is enabled.'
                : isRejected
                    ? 'Your previous submission (${rec['trade_license_number']}) was declined. Review the feedback below and resubmit clear documents.'
                    : hasSubmitted
                        ? 'Your NID, Trade License (${rec['trade_license_number']})${hasAllDocs ? ', and encrypted private documents' : ''} are queued for administrator approval.'
                        : 'Submit your 10–17 digit National ID (NID), Trade License number, and private NID Front/Back + Trade License documents before going On Duty.',
            style: TextStyle(
              color: fgColor,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          if (isRejected && rejectionReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.crimsonBorder),
              ),
              child: Text(
                'Rejection reason: $rejectionReason',
                style: const TextStyle(
                  color: AppColors.crimsonHover,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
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
                  isVerified
                      ? 'Update or Resubmit KYC Documents'
                      : hasSubmitted
                          ? 'Update Verification Documents'
                          : 'Submit NID & Trade License',
                ),
              ),
            )
          else
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isVerified || hasSubmitted) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.amberLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.amberBorder),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Icon(
                            Icons.warning_amber_rounded,
                            color: AppColors.amberDark,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Resubmitting documents immediately revokes your current Verified and On-Duty status until an administrator approves the updated records.',
                              style: TextStyle(
                                color: AppColors.amberDark,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _nidController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'National ID (NID) Number',
                      hintText: '10–17 digit numeric NID',
                    ),
                    validator: (v) {
                      final trimmed = v?.trim() ?? '';
                      if (!RegExp(r'^\d{10,17}$').hasMatch(trimmed)) {
                        return 'Enter a valid 10–17 digit numeric NID number';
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
                        child: _buildDocUploadTile(
                          label: 'NID Front Photo',
                          docType: 'nid_front',
                          objectPath: _nidFrontPath,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildDocUploadTile(
                          label: 'NID Back Photo',
                          docType: 'nid_back',
                          objectPath: _nidBackPath,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildDocUploadTile(
                    label: 'Trade License Document',
                    docType: 'trade_license',
                    objectPath: _tradeLicensePath,
                  ),
                  if (_docError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _docError!,
                      style: const TextStyle(
                        color: AppColors.crimsonHover,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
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
                          onPressed: (_isSubmitting || _uploadingDocType != null)
                              ? null
                              : _submitKyc,
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  isVerified
                                      ? 'RESUBMIT FOR REVIEW'
                                      : 'SUBMIT FOR REVIEW',
                                ),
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

  Widget _buildDocUploadTile({
    required String label,
    required String docType,
    required String? objectPath,
  }) {
    final isUploading = _uploadingDocType == docType;
    final cleanPath = objectPath?.trim() ?? '';
    final isUploaded = cleanPath.isNotEmpty;
    final canPreview = isUploaded &&
        !cleanPath.startsWith('http://') &&
        !cleanPath.startsWith('https://') &&
        !cleanPath.startsWith('private/mechanics/');

    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: (_uploadingDocType != null || _isSubmitting)
                ? null
                : () => _pickAndUploadDocument(docType),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              backgroundColor:
                  isUploaded ? AppColors.emeraldLight : AppColors.cardWhite,
              side: BorderSide(
                color: isUploaded ? AppColors.emeraldDark : AppColors.slateBorder,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: isUploading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    isUploaded ? Icons.check_circle : Icons.add_a_photo_outlined,
                    size: 16,
                    color: isUploaded
                        ? AppColors.emeraldDark
                        : AppColors.chassisText,
                  ),
            label: Text(
              isUploaded ? '$label Added' : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color:
                    isUploaded ? AppColors.emeraldDark : AppColors.chassisText,
              ),
            ),
          ),
        ),
        if (canPreview) ...[
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Preview $label',
            onPressed: () => _previewPrivateDoc(label, cleanPath),
            icon: const Icon(
              Icons.visibility_outlined,
              size: 18,
              color: AppColors.chassisText,
            ),
          ),
        ],
      ],
    );
  }
}
