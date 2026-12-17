import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  // GeoJeep High-Contrast Dark Obsidian & Amber Palette (Matches OperatorDashboardScreen)
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _inputSurface = Color(0xFF222834);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);

  // Route codes to exclude from driver route selection
  static const Set<String> _excludedRouteCodes = {
    'mendez_olivarez',
    'olivarez_peoples_park',
  };

  // Official Bidirectional Terminal Corridors
  static const RouteLookup _officialRoutes = {
    'alfonso_olivarez': 'Alfonso ⇄ Olivarez Terminal',
    'indang_olivarez': 'Indang ⇄ Olivarez Terminal',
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

  bool _isExcludedRoute(String code, String rawName) {
    final normalizedCode = code.trim().toLowerCase();
    final normalizedName = rawName.trim().toLowerCase();
    if (_excludedRouteCodes.contains(normalizedCode)) return true;
    if (normalizedCode.contains('mendez') ||
        normalizedCode.contains('peoples_park')) {
      return true;
    }
    if (normalizedName.contains('mendez') ||
        normalizedName.contains("people's park") ||
        normalizedName.contains('peoples park')) {
      return true;
    }
    return false;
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
        if (code.isNotEmpty && !_isExcludedRoute(code, rawName)) {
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
    } catch (_) {
      if (mounted) {
        setState(() {
          _routesMap = Map<String, String>.from(_officialRoutes);
          _selectedRouteCode = 'alfonso_olivarez';
          _isLoadingRoutes = false;
        });
      }
    }
  }

  Future<bool> _hasDuplicatePendingInvite({
    required String operatorId,
    required String email,
    required String plate,
  }) async {
    try {
      final existing = await _supabase
          .from('driver_invites')
          .select('id, driver_email, jeep_plate_number')
          .eq('operator_id', operatorId)
          .eq('status', 'pending');

      for (final row in existing) {
        final rowEmail = (row['driver_email']?.toString() ?? '')
            .trim()
            .toLowerCase();
        final rowPlate = (row['jeep_plate_number']?.toString() ?? '')
            .trim()
            .toUpperCase();
        if (rowEmail == email || rowPlate == plate) {
          return true;
        }
      }
    } catch (_) {
      // Skip duplicate check if table policy blocks read
    }
    return false;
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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Session expired. Please log in again.')),
        );
        setState(() => _isSending = false);
      }
      return;
    }

    try {
      final sanitizedEmail = _emailController.text.trim().toLowerCase();
      final sanitizedName = _nameController.text.trim();
      final sanitizedLicense = _licenseController.text.trim().toUpperCase();
      final sanitizedPlate = _plateController.text.trim().toUpperCase();
      final parsedCapacity =
          (int.tryParse(_capacityController.text.trim()) ?? 16).clamp(1, 40);

      final isDuplicate = await _hasDuplicatePendingInvite(
        operatorId: operatorId,
        email: sanitizedEmail,
        plate: sanitizedPlate,
      );

      if (isDuplicate) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: _accentAmber,
              content: Text(
                'A pending invite for this email or plate number already exists.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          );
        }
        return;
      }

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
            backgroundColor: const Color(0xFF15803D),
            content: Text(
              'Driver invite (${_hasIotHardware ? "ESP32 Sensor Unit" : "GPS-Only Unit"}) sent to Admin for approval!',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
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
      labelStyle: const TextStyle(color: _textSecondary, fontSize: 13.5),
      hintStyle: TextStyle(color: _textSecondary.withValues(alpha: 0.45)),
      filled: true,
      fillColor: _inputSurface,
      prefixIcon: Icon(icon, color: _glowGold, size: 22),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _glowGold, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.4),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.6),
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
    final String? safeDropdownValue =
        _routesMap.containsKey(_selectedRouteCode) ? _selectedRouteCode : null;

    return Scaffold(
      backgroundColor: _bgObsidian,
      appBar: AppBar(
        title: const Text(
          'Invite Fleet Driver',
          style: TextStyle(
            color: _textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        backgroundColor: _cardSurface,
        iconTheme: const IconThemeData(color: _glowGold),
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.5),
          child: Container(
            height: 1.5,
            color: _accentAmber.withValues(alpha: 0.55),
          ),
        ),
      ),
      body: _isLoadingRoutes
          ? const Center(child: CircularProgressIndicator(color: _accentAmber))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.55),
                    width: 1.4,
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
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: _textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Enter driver details, vehicle plate, seating capacity, and designated bidirectional corridor for Admin approval.',
                        style: TextStyle(
                          color: _textSecondary,
                          fontSize: 13.5,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 22),

                      // Driver Full Name
                      TextFormField(
                        controller: _nameController,
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        textCapitalization: TextCapitalization.words,
                        decoration: _inputStyle(
                          'Driver Full Name',
                          Icons.person_rounded,
                          hint: 'Juan Dela Cruz',
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Please input driver name'
                            : null,
                      ),
                      const SizedBox(height: 15),

                      // Driver Email Address
                      TextFormField(
                        controller: _emailController,
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        keyboardType: TextInputType.emailAddress,
                        decoration: _inputStyle(
                          'Driver Email Address',
                          Icons.email_rounded,
                          hint: 'driver@example.com',
                        ),
                        validator: (val) {
                          final email = val?.trim() ?? '';
                          final emailRegex =
                              RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
                          if (!emailRegex.hasMatch(email)) {
                            return 'Please supply a valid email address';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 15),

                      // LTO Driver License Number
                      TextFormField(
                        controller: _licenseController,
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        textCapitalization: TextCapitalization.characters,
                        decoration: _inputStyle(
                          'LTO Driver License Number',
                          Icons.badge_rounded,
                          hint: 'N01-12-345678',
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'License number required'
                            : null,
                      ),
                      const SizedBox(height: 15),

                      // Jeepney Plate Number & Max Seats Row
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: _plateController,
                              style: const TextStyle(
                                color: _textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                              textCapitalization: TextCapitalization.characters,
                              decoration: _inputStyle(
                                'Jeepney Plate Number',
                                Icons.directions_bus_filled_rounded,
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
                              style: const TextStyle(
                                color: _textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: _inputStyle(
                                'Max Seats',
                                Icons.event_seat_rounded,
                                hint: '16',
                              ),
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
                      const SizedBox(height: 15),

                      // Operator Designated Route Dropdown
                      DropdownButtonFormField<String>(
                        value: safeDropdownValue,
                        dropdownColor: _cardSurface,
                        icon: const Icon(
                          Icons.arrow_drop_down_rounded,
                          color: _glowGold,
                          size: 28,
                        ),
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                        isExpanded: true,
                        decoration: _inputStyle(
                          'Operator Designated Route',
                          Icons.swap_horiz_rounded,
                        ),
                        items: _routesMap.entries.map((entry) {
                          return DropdownMenuItem<String>(
                            value: entry.key,
                            child: Text(
                              entry.value,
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

                      // Hybrid Hardware Toggle (ESP32 Sensor vs Phone-Only GPS)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: _inputSurface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _hasIotHardware
                                ? Colors.lightBlueAccent.withValues(alpha: 0.75)
                                : _accentAmber.withValues(alpha: 0.55),
                            width: 1.3,
                          ),
                        ),
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: Icon(
                            _hasIotHardware
                                ? Icons.sensors_rounded
                                : Icons.phone_android_rounded,
                            color: _hasIotHardware
                                ? Colors.lightBlueAccent
                                : _glowGold,
                            size: 26,
                          ),
                          title: const Text(
                            'ESP32 Passenger Sensor Installed',
                            style: TextStyle(
                              color: _textPrimary,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              _hasIotHardware
                                  ? 'Prototype Mode: Auto-counts seats via ESP32 sensor.'
                                  : 'Standard Mode: Phone-only GPS with quick load buttons.',
                              style: const TextStyle(
                                color: _textSecondary,
                                fontSize: 12.5,
                                height: 1.3,
                              ),
                            ),
                          ),
                          value: _hasIotHardware,
                          activeThumbColor: Colors.lightBlueAccent,
                          onChanged: (val) =>
                              setState(() => _hasIotHardware = val),
                        ),
                      ),
                      const SizedBox(height: 26),

                      // Submit Button
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accentAmber,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                            elevation: 3,
                          ),
                          onPressed: _isSending ? null : _sendDriverInvite,
                          child: _isSending
                              ? const SizedBox(
                                  height: 24,
                                  width: 24,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : const Text(
                                  'DISPATCH INVITATION',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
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