import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RouteLookup = Map<String, String>;

class OperatorInviteScreen extends StatefulWidget {
  const OperatorInviteScreen({super.key});

  @override
  State<OperatorInviteScreen> createState() => _OperatorInviteScreenState();
}

class _OperatorInviteScreenState extends State<OperatorInviteScreen> {
  final _supabase = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();

  // GeoJeep Dark Obsidian & Amber Palette
  static const Color _bgObsidian = Color(0xFF12151A);
  static const Color _cardSurface = Color(0xFF1C2026);
  static const Color _inputSurface = Color(0xFF252A32);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFF59E0B);

  // Official Bidirectional Terminal Corridors
  static const RouteLookup _officialRoutes = {
    'alfonso_olivarez': 'Alfonso ⇄ Olivarez Terminal',
    'indang_olivarez': 'Indang ⇄ Olivarez Terminal',
    'mendez_olivarez': 'Mendez ⇄ Olivarez Terminal',
    'olivarez_peoples_park': "Olivarez Terminal ⇄ People's Park",
  };

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _licenseController = TextEditingController();
  final TextEditingController _plateController = TextEditingController();
  final TextEditingController _capacityController =
      TextEditingController(text: '16');

  bool _isSending = false;
  bool _isLoadingRoutes = true;
  bool _hasIotHardware = false;
  RouteLookup _routesMap = Map<String, String>.from(_officialRoutes);
  String _selectedRouteCode = 'alfonso_olivarez';

  @override
  void initState() {
    super.initState();
    _loadRoutes();
  }

  String _formatBidirectionalName(String rawName) {
    final normalized = rawName.trim().replaceAll('↔', '⇄');
    if (normalized.contains('⇄')) return normalized;
    if (normalized.contains('<->')) {
      return normalized.replaceAll('<->', '⇄');
    }
    if (normalized.contains(' - ')) {
      return normalized.replaceFirst(' - ', ' ⇄ ');
    }
    if (normalized.toLowerCase().contains(' to ')) {
      final idx = normalized.toLowerCase().indexOf(' to ');
      return '${normalized.substring(0, idx).trim()} ⇄ ${normalized.substring(idx + 4).trim()}';
    }
    return normalized;
  }

  Future<void> _loadRoutes() async {
    try {
      final routesRes = await _supabase
          .from('routes')
          .select('route_code, route_name')
          .order('route_name');

      final RouteLookup loaded = {};
      for (final row in routesRes) {
        final code = row['route_code']?.toString().trim() ?? '';
        final rawName = row['route_name']?.toString().trim() ?? '';
        if (code.isNotEmpty) {
          loaded[code] = rawName.isNotEmpty
              ? _formatBidirectionalName(rawName)
              : (_officialRoutes[code] ?? code);
        }
      }

      if (mounted) {
        setState(() {
          _routesMap = loaded.isNotEmpty
              ? loaded
              : Map<String, String>.from(_officialRoutes);
          if (!_routesMap.containsKey(_selectedRouteCode)) {
            _selectedRouteCode = _routesMap.keys.first;
          }
          _isLoadingRoutes = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _routesMap = Map<String, String>.from(_officialRoutes);
          _selectedRouteCode = 'alfonso_olivarez';
          _isLoadingRoutes = false;
        });
      }
    }
  }

  Future<void> _sendDriverInvite() async {
    if (!_formKey.currentState!.validate()) return;

    if (!_routesMap.containsKey(_selectedRouteCode)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a designated route.')),
      );
      return;
    }

    setState(() => _isSending = true);
    final operatorId = _supabase.auth.currentUser?.id;

    if (operatorId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session expired. Please log in again.')),
      );
      setState(() => _isSending = false);
      return;
    }

    try {
      final sanitizedEmail = _emailController.text.trim().toLowerCase();
      final sanitizedName = _nameController.text.trim();
      final sanitizedLicense = _licenseController.text.trim().toUpperCase();
      final sanitizedPlate = _plateController.text.trim().toUpperCase();
      final parsedCapacity =
          (int.tryParse(_capacityController.text.trim()) ?? 16).clamp(1, 40);

      final invitePayload = <String, dynamic>{
        'operator_id': operatorId,
        'driver_email': sanitizedEmail,
        'driver_name': sanitizedName,
        'license_number': sanitizedLicense,
        'jeep_plate_number': sanitizedPlate,
        'designated_route_code': _selectedRouteCode,
        'max_capacity': parsedCapacity,
        'allow_subroutes': false,
        'has_iot_hardware': _hasIotHardware,
        'status': 'pending',
        'created_at': DateTime.now().toIso8601String(),
      };

      try {
        await _supabase.from('driver_invites').insert(invitePayload);
      } catch (_) {
        // Fallback if has_iot_hardware column is not yet added in Supabase
        invitePayload.remove('has_iot_hardware');
        await _supabase.from('driver_invites').insert(invitePayload);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green,
            content: Text(
              'Driver invite (${_hasIotHardware ? "ESP32 Sensor Unit" : "GPS-Only Unit"}) sent to Admin for approval!',
            ),
          ),
        );
        _formKey.currentState!.reset();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text('Error dispatching invite: ${e.toString()}'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  InputDecoration _inputStyle(String label, IconData icon, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(color: Colors.white60),
      hintStyle: const TextStyle(color: Colors.white30),
      filled: true,
      fillColor: _inputSurface,
      prefixIcon: Icon(icon, color: _glowGold),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _accentAmber, width: 1.6),
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _nameController.dispose();
    _licenseController.dispose();
    _plateController.dispose();
    _capacityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgObsidian,
      appBar: AppBar(
        title: const Text(
          'Fleet Management',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        backgroundColor: _cardSurface,
        iconTheme: const IconThemeData(color: _glowGold),
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            height: 1,
            color: _accentAmber.withValues(alpha: 0.35),
          ),
        ),
      ),
      body: _isLoadingRoutes
          ? const Center(child: CircularProgressIndicator(color: _accentAmber))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20.0),
              child: Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.45),
                    width: 1.2,
                  ),
                ),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Register New Fleet Driver',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Enter driver credentials, vehicle plate, seating capacity, and assigned terminal corridor for Admin audit approval.',
                        style: TextStyle(color: Colors.white60, fontSize: 13),
                      ),
                      const SizedBox(height: 26),

                      // Driver Full Name
                      TextFormField(
                        controller: _nameController,
                        style: const TextStyle(color: Colors.white),
                        decoration:
                            _inputStyle('Driver Full Name', Icons.person),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Please input driver name'
                            : null,
                      ),
                      const SizedBox(height: 16),

                      // Driver Email Address
                      TextFormField(
                        controller: _emailController,
                        style: const TextStyle(color: Colors.white),
                        keyboardType: TextInputType.emailAddress,
                        decoration:
                            _inputStyle('Driver Email Address', Icons.email),
                        validator: (val) => val == null || !val.contains('@')
                            ? 'Please supply a valid email'
                            : null,
                      ),
                      const SizedBox(height: 16),

                      // LTO Driver License Number
                      TextFormField(
                        controller: _licenseController,
                        style: const TextStyle(color: Colors.white),
                        textCapitalization: TextCapitalization.characters,
                        decoration: _inputStyle(
                            'LTO Driver License Number', Icons.badge),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'License number required'
                            : null,
                      ),
                      const SizedBox(height: 16),

                      // Jeepney Plate Number & Max Seats Row
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: _plateController,
                              style: const TextStyle(color: Colors.white),
                              textCapitalization: TextCapitalization.characters,
                              decoration: _inputStyle(
                                'Jeepney Plate Number',
                                Icons.directions_bus,
                                hint: 'DXG 909',
                              ),
                              validator: (val) =>
                                  val == null || val.trim().isEmpty
                                      ? 'Plate required'
                                      : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _capacityController,
                              style: const TextStyle(color: Colors.white),
                              keyboardType: TextInputType.number,
                              decoration:
                                  _inputStyle('Max Seats', Icons.event_seat),
                              validator: (val) {
                                final seats = int.tryParse(val?.trim() ?? '');
                                if (seats == null || seats < 1 || seats > 40) {
                                  return '1–40';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Operator Designated Route Dropdown
                      DropdownButtonFormField<String>(
                        initialValue: _selectedRouteCode,
                        dropdownColor: _cardSurface,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        isExpanded: true,
                        decoration: _inputStyle(
                            'Operator Designated Route', Icons.alt_route),
                        items: _routesMap.entries.map((entry) {
                          return DropdownMenuItem<String>(
                            value: entry.key,
                            child: Text(
                              entry.value,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedRouteCode = val);
                          }
                        },
                        validator: (val) => val == null || val.isEmpty
                            ? 'Please select a designated route'
                            : null,
                      ),
                      const SizedBox(height: 16),

                      // Hybrid Hardware Toggle (ESP32 ToF Sensor vs Phone-Only GPS)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: _inputSurface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _hasIotHardware
                                ? Colors.lightBlueAccent.withValues(alpha: 0.7)
                                : _accentAmber.withValues(alpha: 0.45),
                          ),
                        ),
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: Icon(
                            _hasIotHardware
                                ? Icons.sensors
                                : Icons.phone_android,
                            color: _hasIotHardware
                                ? Colors.lightBlueAccent
                                : _glowGold,
                          ),
                          title: const Text(
                            'ESP32 Passenger Sensor Installed',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            _hasIotHardware
                                ? 'Prototype Mode: Auto-counts seats via ESP32 + ToF BLE.'
                                : 'Standard Mode: Phone-only GPS with quick load buttons.',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                          value: _hasIotHardware,
                          activeThumbColor: Colors.lightBlueAccent,
                          onChanged: (val) =>
                              setState(() => _hasIotHardware = val),
                        ),
                      ),
                      const SizedBox(height: 28),

                      // Submit Button
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accentAmber,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(30)),
                            elevation: 3,
                          ),
                          onPressed: _isSending ? null : _sendDriverInvite,
                          child: _isSending
                              ? const SizedBox(
                                  height: 24,
                                  width: 24,
                                  child: CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2.5),
                                )
                              : const Text(
                                  'DISPATCH INVITATION',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.0),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}