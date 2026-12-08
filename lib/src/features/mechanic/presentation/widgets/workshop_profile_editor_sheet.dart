import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';

/// Modal bottom sheet allowing mechanics to edit workshop name, address,
/// and supported fault specializations.
class WorkshopProfileEditorSheet extends StatefulWidget {
  final String initialName;
  final String initialAddress;
  final List<String> initialFaultSpecializations;
  final Future<void> Function(Map<String, dynamic> updatedProfile) onSaved;
  final SupabaseService? supabaseService;

  const WorkshopProfileEditorSheet({
    super.key,
    required this.initialName,
    required this.initialAddress,
    required this.initialFaultSpecializations,
    required this.onSaved,
    this.supabaseService,
  });

  static const List<String> canonicalFaultSpecializations = [
    'Dead Battery',
    'Flat Tire',
    'Mechanical Failure',
    'Fuel Delivery',
    'Lockout',
    'Towing Required',
    'General Automotive Breakdown',
  ];

  @override
  State<WorkshopProfileEditorSheet> createState() =>
      _WorkshopProfileEditorSheetState();
}

class _WorkshopProfileEditorSheetState
    extends State<WorkshopProfileEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController =
      TextEditingController(text: widget.initialName);
  late final TextEditingController _addressController =
      TextEditingController(text: widget.initialAddress);
  late final SupabaseService _db =
      widget.supabaseService ?? SupabaseService();

  late List<String> _selectedFaults;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedFaults = List<String>.from(widget.initialFaultSpecializations);
    if (_selectedFaults.isEmpty) {
      _selectedFaults = ['General Automotive Breakdown'];
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_selectedFaults.isEmpty) {
      setState(() => _error = 'Select at least one service specialization.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final updated = await _db.updateMechanicWorkshopProfile(
        workshopName: _nameController.text.trim(),
        workshopAddress: _addressController.text.trim(),
        faultSpecializations: _selectedFaults,
      );
      await widget.onSaved(updated);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = ErrorFormatter.format(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      decoration: const BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Edit Workshop Profile',
                    style: TextStyle(
                      color: AppColors.chassisText,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  IconButton(
                    onPressed:
                        _isSaving ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: AppColors.slateMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Workshop Name',
                  hintText: 'e.g. Dhaka Quick Rescue Garage',
                ),
                validator: (v) {
                  if ((v?.trim().length ?? 0) < 3) {
                    return 'Enter a workshop name (at least 3 characters)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _addressController,
                decoration: const InputDecoration(
                  labelText: 'Workshop Address',
                  hintText: 'Area, Road, and City',
                ),
                validator: (v) {
                  if ((v?.trim().length ?? 0) < 4) {
                    return 'Enter a valid workshop address';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              const Text(
                'Service Specializations',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WorkshopProfileEditorSheet.canonicalFaultSpecializations
                    .map((fault) {
                  final selected = _selectedFaults.contains(fault);
                  return FilterChip(
                    label: Text(
                      fault,
                      style: TextStyle(
                        color: selected ? Colors.white : AppColors.chassisText,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: selected,
                    selectedColor: AppColors.caliperCrimson,
                    checkmarkColor: Colors.white,
                    onSelected: (value) {
                      setState(() {
                        _error = null;
                        if (value) {
                          if (!_selectedFaults.contains(fault)) {
                            _selectedFaults.add(fault);
                          }
                        } else {
                          _selectedFaults.remove(fault);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.crimsonHover,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _save,
                  child: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('SAVE WORKSHOP PROFILE'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
