import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';

/// Post-settlement 5-star technician rating dialog.
class DispatchReviewDialog extends StatefulWidget {
  final VoidCallback onLater;
  final Future<void> Function(int rating, String comment) onSubmit;

  const DispatchReviewDialog({
    super.key,
    required this.onLater,
    required this.onSubmit,
  });

  @override
  State<DispatchReviewDialog> createState() => _DispatchReviewDialogState();
}

class _DispatchReviewDialogState extends State<DispatchReviewDialog> {
  int _selectedRating = 5;
  final TextEditingController _commentController = TextEditingController();
  bool _isSubmitting = false;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text(
        'Rate Your Technician',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'How was the roadside repair and diagnostic response?',
            style: TextStyle(color: AppColors.slateMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(5, (index) {
              final star = index + 1;
              return IconButton(
                icon: Icon(
                  star <= _selectedRating ? Icons.star : Icons.star_border,
                  color: const Color(0xFFF59E0B),
                  size: 32,
                ),
                onPressed: () => setState(() => _selectedRating = star),
              );
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _commentController,
            decoration: InputDecoration(
              hintText: 'Share feedback regarding the service...',
              hintStyle:
                  const TextStyle(color: AppColors.slateMuted, fontSize: 12),
              filled: true,
              fillColor: AppColors.surfaceTint,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.slateBorder),
              ),
            ),
            maxLines: 2,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : widget.onLater,
          child:
              const Text('LATER', style: TextStyle(color: AppColors.slateMuted)),
        ),
        ElevatedButton(
          onPressed: _isSubmitting
              ? null
              : () async {
                  setState(() => _isSubmitting = true);
                  try {
                    await widget.onSubmit(
                      _selectedRating,
                      _commentController.text.trim(),
                    );
                  } finally {
                    if (mounted) setState(() => _isSubmitting = false);
                  }
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.caliperCrimson,
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : const Text(
                  'SUBMIT REVIEW',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
        ),
      ],
    );
  }
}
