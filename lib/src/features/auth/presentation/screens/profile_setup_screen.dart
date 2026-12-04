import 'package:flutter/material.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../app/router/app_routes.dart';
import '../../../../app/router/route_guards.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../motorist_home/presentation/screens/emergency_home_screen.dart';

class ProfileSetupScreen extends StatefulWidget {
  final String phoneNumber;

  const ProfileSetupScreen({super.key, required this.phoneNumber});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _modelController = TextEditingController();
  final TextEditingController _plateController = TextEditingController();

  String _selectedVehicleType = 'Passenger Car';
  String _selectedFuelType = 'Octane';
  bool _isSaving = false;

  final List<String> _vehicleTypes = [
    'Passenger Car',
    'Motorcycle',
    'Light Commercial',
  ];
  final List<String> _fuelTypes = ['Octane', 'Petrol', 'Diesel', 'CNG', 'EV'];

  @override
  void dispose() {
    _nameController.dispose();
    _modelController.dispose();
    _plateController.dispose();
    super.dispose();
  }

  Future<void> _finishSetup() async {
    setState(() => _isSaving = true);
    try {
      final name = _nameController.text.trim();
      final model = _modelController.text.trim();
      final plate = _plateController.text.trim();
      final db = SupabaseService();

      await db.createOrUpdateProfile(
        fullName: name.isNotEmpty ? name : 'Motorist',
        phone: widget.phoneNumber,
      );

      if (model.isNotEmpty && plate.isNotEmpty) {
        try {
          await db.addVehicle(
            model: model,
            plate: plate,
            type: _selectedVehicleType,
            fuel: _selectedFuelType,
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Profile saved, but vehicle could not be saved: ${ErrorFormatter.format(e)}',
                ),
                backgroundColor: AppColors.crimsonHover,
              ),
            );
          }
        }
      }

      if (mounted) {
        navigateRoot(
          context,
          route: AppRoutes.home,
          fallbackWidget: const EmergencyHomeScreen(),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorFormatter.format(e)),
            backgroundColor: AppColors.caliperCrimson,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.porcelainBg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _isSaving ? null : _finishSetup,
                  child: const Text(
                    'Set up later',
                    style: TextStyle(
                      color: AppColors.slateMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Complete Profile',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Add your vehicle details for rapid roadside technician triage.',
                style: TextStyle(color: AppColors.slateMuted, fontSize: 12.5),
              ),
              const SizedBox(height: 22),
              const Text(
                'Full Name',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _nameController,
                style: const TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
                decoration: const InputDecoration(
                  hintText: 'e.g. Tanvir Ahmed',
                  prefixIcon: Icon(
                    Icons.person_outline,
                    color: AppColors.slateMuted,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Primary Vehicle Category',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _vehicleTypes.map((type) {
                  final selected = _selectedVehicleType == type;
                  return ChoiceChip(
                    label: Text(type),
                    selected: selected,
                    onSelected: (_) =>
                        setState(() => _selectedVehicleType = type),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              const Text(
                'Vehicle Model & Plate (Optional)',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _modelController,
                style: const TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
                decoration: const InputDecoration(
                  hintText: 'Model (e.g. Toyota Corolla Axio)',
                  prefixIcon: Icon(
                    Icons.directions_car_outlined,
                    color: AppColors.slateMuted,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _plateController,
                textCapitalization: TextCapitalization.characters,
                style: const TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                decoration: const InputDecoration(
                  hintText: 'License Plate (e.g. DHAKA METRO GA-11-2034)',
                  prefixIcon: Icon(
                    Icons.pin_outlined,
                    color: AppColors.slateMuted,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Fuel Type',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _fuelTypes.map((fuel) {
                  final selected = _selectedFuelType == fuel;
                  return ChoiceChip(
                    label: Text(fuel),
                    selected: selected,
                    onSelected: (_) => setState(() => _selectedFuelType = fuel),
                  );
                }).toList(),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _finishSetup,
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('COMPLETE REGISTRATION'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
