import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'double_back_exit.dart';
import 'logout_helper.dart';

typedef AdminRecord = Map<String, dynamic>;
typedef RouteLookup = Map<String, String>;

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _supabase = Supabase.instance.client;

  // GeoJeep Uniform High-Contrast Dark Obsidian & Amber Palette
  // (Matches OperatorDashboardScreen & CommuterScreen)
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _inputSurface = Color(0xFF222834);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);
  static const Color _accentMint = Color(0xFF34D399);
  static const Color _accentBlue = Color(0xFF38BDF8);

  // Tagaytay / Cavite Corridor Default Center
  static const LatLng _defaultMapCenter = LatLng(14.1153, 120.9621);

  static const RouteLookup _defaultRoutes = {
    'alfonso_olivarez': 'Alfonso ⇄ Olivarez',
    'indang_olivarez': 'Indang ⇄ Olivarez',
  };

  List<AdminRecord> _allDrivers = [];
  List<AdminRecord> _filteredDrivers = [];
  List<AdminRecord> _pendingOperators = [];
  List<AdminRecord> _pendingDriverInvites = [];
  RouteLookup _routesMap = Map<String, String>.from(_defaultRoutes);
  Map<String, String> _operatorNamesMap = {};

  final Map<String, Map<String, dynamic>> _driverTelemetryMap = {};
  final Map<String, Map<String, dynamic>> _driverSessionMap = {};
  final MapController _adminMapController = MapController();
  String? _focusedDriverId;

  bool _isLoading = true;
  int _activeCount = 0;
  int _currentTabIndex = 0; // 0 = Fleet, 1 = Live Map, 2 = Ops, 3 = Invites
  String _fleetStatusFilter = 'ALL'; // ALL, ONLINE, OFFLINE

  final TextEditingController _searchController = TextEditingController();

  StreamSubscription<List<AdminRecord>>? _locationsStream;
  StreamSubscription<List<AdminRecord>>? _sessionsStream;

  @override
  void initState() {
    super.initState();
    _refreshAllData();
    _subscribeToLiveTelemetry();
    _searchController.addListener(_filterDrivers);
  }

  @override
  void dispose() {
    _locationsStream?.cancel();
    _sessionsStream?.cancel();
    _searchController.dispose();
    _adminMapController.dispose();
    super.dispose();
  }

  // ============================================================
  // HELPERS & PARSERS
  // ============================================================

  double? _parseCoord(dynamic val) {
    if (val is num && val.isFinite) return val.toDouble();
    if (val is String) return double.tryParse(val);
    return null;
  }

  double _parseSpeedKmh(Map<String, dynamic>? row) {
    if (row == null) return 0.0;
    final num? raw = (row['speed_kmh'] as num?) ?? (row['speed'] as num?);
    if (raw == null || !raw.isFinite || raw <= 0) return 0.0;
    return raw.toDouble().clamp(0.0, 150.0);
  }

  String _normalizeRouteCode(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll('⇄', '_')
        .replaceAll('↔', '_')
        .replaceAll('<->', '_')
        .replaceAll('-', '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
  }

  String _formatBidirectionalName(String rawName) {
    final normalized = rawName.trim().replaceAll('↔', '⇄');
    if (normalized.contains('⇄')) return normalized;
    if (normalized.contains('<->')) return normalized.replaceAll('<->', '⇄');
    if (normalized.contains(' - ')) {
      return normalized.replaceFirst(' - ', ' ⇄ ');
    }
    if (normalized.toLowerCase().contains(' to ')) {
      final idx = normalized.toLowerCase().indexOf(' to ');
      return '${normalized.substring(0, idx).trim()} ⇄ ${normalized.substring(idx + 4).trim()}';
    }
    return normalized;
  }

  String _formatFallbackRouteCode(String code) {
    final clean = _normalizeRouteCode(code);
    if (clean.isEmpty || clean == 'off_shift') return 'No Route Assigned';
    final parts = clean
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) =>
            '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}')
        .toList();
    if (parts.length >= 2) {
      return '${parts[0]} ⇄ ${parts.sublist(1).join(' ')}';
    }
    return parts.join(' ');
  }

  String _getRouteDisplay(String? rawCode) {
    final code = _normalizeRouteCode(rawCode ?? '');
    if (code.isEmpty || code == 'off_shift') return 'No Route Assigned';
    return _routesMap[code] ?? _formatFallbackRouteCode(code);
  }

  String _formatRelativeTime(dynamic rawDate) {
    if (rawDate == null) return 'No ping yet';
    final parsed = DateTime.tryParse(rawDate.toString())?.toLocal();
    if (parsed == null) return rawDate.toString();

    final diff = DateTime.now().difference(parsed);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';

    final month = parsed.month.toString().padLeft(2, '0');
    final day = parsed.day.toString().padLeft(2, '0');
    return '${parsed.year}-$month-$day';
  }

  // ============================================================
  // REAL-TIME FLEET STREAMS
  // ============================================================

  void _subscribeToLiveTelemetry() {
    _locationsStream?.cancel();
    _locationsStream = _supabase
        .from('driver_locations')
        .stream(primaryKey: ['driver_id']).listen((locations) {
      if (!mounted) return;

      for (final loc in locations) {
        final dId = loc['driver_id']?.toString() ?? '';
        if (dId.isNotEmpty) {
          final isActive = loc['is_active'] == true;
          _driverTelemetryMap[dId] = {
            'is_active': isActive,
            'latitude': _parseCoord(loc['latitude']),
            'longitude': _parseCoord(loc['longitude']),
            'speed_kmh': isActive ? _parseSpeedKmh(loc) : 0.0,
            'route_code': loc['route_code'],
            'occupied_seats': loc['occupied_seats'],
            'max_capacity': loc['max_capacity'],
            'last_updated': loc['last_updated'],
          };
        }
      }
      _applyLiveTelemetryToDrivers();
    });

    _sessionsStream?.cancel();
    _sessionsStream = _supabase
        .from('active_driver_sessions')
        .stream(primaryKey: ['driver_id']).listen((sessions) {
      if (!mounted) return;

      _driverSessionMap.clear();
      for (final s in sessions) {
        final dId = s['driver_id']?.toString() ?? '';
        if (dId.isNotEmpty) {
          _driverSessionMap[dId] = AdminRecord.from(s);
        }
      }
      _applyLiveTelemetryToDrivers();
    });
  }

  void _applyLiveTelemetryToDrivers() {
    if (_allDrivers.isEmpty || !mounted) return;

    final updated = _allDrivers.map((driver) {
      final dId = driver['driver_id'].toString();
      final loc = _driverTelemetryMap[dId];
      final sess = _driverSessionMap[dId];

      final bool isOnline = (loc?['is_active'] == true) ||
          (sess?['duty_status']?.toString().toLowerCase() == 'on_duty');
      final int occupied = (sess?['occupied_seats'] as num?)?.toInt() ??
          (loc?['occupied_seats'] as num?)?.toInt() ??
          (driver['occupied_seats'] as num?)?.toInt() ??
          0;
      final int capacity = (driver['max_capacity'] as num?)?.toInt() ??
          (sess?['max_capacity'] as num?)?.toInt() ??
          16;

      return <String, dynamic>{
        ...driver,
        'is_active': isOnline,
        'route_code': sess?['route_code'] ??
            loc?['route_code'] ??
            driver['route_code'],
        'occupied_seats': occupied,
        'max_capacity': capacity,
        'speed_kmh': isOnline ? (loc?['speed_kmh'] ?? 0.0) : 0.0,
        'latitude': loc?['latitude'] ?? driver['latitude'],
        'longitude': loc?['longitude'] ?? driver['longitude'],
        'last_ping': loc?['last_updated'] ?? driver['last_ping'],
      };
    }).toList();

    setState(() {
      _allDrivers = updated;
      _activeCount = updated.where((d) => d['is_active'] == true).length;
    });
    _filterDrivers();
  }

  // ============================================================
  // SUPABASE DATA FETCHING
  // ============================================================

  Future<void> _refreshAllData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    await Future.wait([
      _fetchRoutesAndOperators(),
      _fetchDashboardData(),
      _fetchPendingOperators(),
      _fetchPendingDriverInvites(),
    ]);

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchRoutesAndOperators() async {
    final RouteLookup loadedRoutes = Map<String, String>.from(_defaultRoutes);
    try {
      final routesRes = await _supabase
          .from('routes')
          .select('route_code, route_name')
          .order('route_name');

      for (final r in routesRes) {
        final code = _normalizeRouteCode(r['route_code']?.toString() ?? '');
        final rawName = r['route_name']?.toString() ?? '';
        if (code.isNotEmpty) {
          loadedRoutes[code] = rawName.isNotEmpty
              ? _formatBidirectionalName(rawName)
              : _formatFallbackRouteCode(code);
        }
      }
    } catch (e) {
      debugPrint('Admin routes lookup fallback: $e');
    }

    final Map<String, String> opNames = {};
    try {
      final opsRes = await _supabase
          .from('users')
          .select('id, full_name, business_name')
          .eq('role', 'operator');

      for (final op in opsRes) {
        final id = op['id']?.toString() ?? '';
        final biz = op['business_name']?.toString().trim() ?? '';
        final name = op['full_name']?.toString().trim() ?? '';
        if (id.isNotEmpty) {
          opNames[id] = biz.isNotEmpty ? biz : name;
        }
      }
    } catch (e) {
      debugPrint('Admin operator names lookup fallback: $e');
    }

    if (!mounted) return;
    setState(() {
      _routesMap = loadedRoutes;
      _operatorNamesMap = opNames;
    });
  }

  // 1. LIVE FLEET STATUS (All registered drivers + GPS coordinates & telemetry)
  Future<void> _fetchDashboardData() async {
    try {
      List<dynamic> driversRes;
      try {
        driversRes = await _supabase
            .from('users')
            .select(
              'id, full_name, operator_id, jeep_plate_number, designated_route_code, max_capacity, account_status, has_iot_hardware',
            )
            .eq('role', 'driver')
            .order('full_name');
      } catch (_) {
        driversRes = await _supabase
            .from('users')
            .select(
              'id, full_name, operator_id, jeep_plate_number, designated_route_code, account_status',
            )
            .eq('role', 'driver')
            .order('full_name');
      }

      List<dynamic> locationsRes;
      try {
        locationsRes = await _supabase.from('driver_locations').select(
            'driver_id, latitude, longitude, speed, is_active, route_code, occupied_seats, max_capacity, has_iot_hardware, last_updated');
      } catch (_) {
        locationsRes = await _supabase.from('driver_locations').select(
            'driver_id, latitude, longitude, is_active, route_code, last_updated');
      }

      List<dynamic> sessionsRes = [];
      try {
        sessionsRes = await _supabase.from('active_driver_sessions').select(
            'driver_id, duty_status, route_code, occupied_seats, max_capacity');
      } catch (_) {}

      final Map<String, AdminRecord> locationMap = {
        for (final loc in locationsRes)
          loc['driver_id'].toString(): AdminRecord.from(loc)
      };

      final Map<String, AdminRecord> sessionMap = {
        for (final s in sessionsRes)
          s['driver_id'].toString(): AdminRecord.from(s)
      };

      final List<AdminRecord> mergedDrivers =
          List<AdminRecord>.from(driversRes).map((userRow) {
        final dId = userRow['id'].toString();
        final locRow = locationMap[dId];
        final sessRow = sessionMap[dId];
        final bool hasHardware = userRow['has_iot_hardware'] == true ||
            locRow?['has_iot_hardware'] == true;
        final bool isActive = (locRow?['is_active'] == true) ||
            (sessRow?['duty_status']?.toString().toLowerCase() == 'on_duty');

        return <String, dynamic>{
          'driver_id': dId,
          'operator_id': userRow['operator_id']?.toString() ?? '',
          'full_name': userRow['full_name'] ?? 'Driver Profile',
          'jeep_plate_number':
              userRow['jeep_plate_number'] ?? 'Pending Setup',
          'is_active': isActive,
          'route_code': sessRow?['route_code'] ??
              locRow?['route_code'] ??
              userRow['designated_route_code'] ??
              'OFF SHIFT',
          'occupied_seats': (sessRow?['occupied_seats'] as num?)?.toInt() ??
              (locRow?['occupied_seats'] as num?)?.toInt() ??
              0,
          'max_capacity': (userRow['max_capacity'] as num?)?.toInt() ??
              (sessRow?['max_capacity'] as num?)?.toInt() ??
              16,
          'speed_kmh': isActive ? _parseSpeedKmh(locRow) : 0.0,
          'latitude': _parseCoord(locRow?['latitude']),
          'longitude': _parseCoord(locRow?['longitude']),
          'last_ping': locRow?['last_updated'],
          'has_iot_hardware': hasHardware,
        };
      }).toList();

      if (!mounted) return;

      setState(() {
        _allDrivers = mergedDrivers;
        _activeCount =
            _allDrivers.where((driver) => driver['is_active'] == true).length;
      });
      _filterDrivers();
    } catch (e) {
      debugPrint('Admin Fleet Fetch Error: $e');
    }
  }

  // 2. PENDING OPERATOR VERIFICATIONS
  Future<void> _fetchPendingOperators() async {
    try {
      final data = await _supabase
          .from('users')
          .select(
            'id, full_name, email, business_name, account_status, created_at',
          )
          .eq('role', 'operator')
          .eq('account_status', 'pending');

      if (!mounted) return;

      setState(() {
        _pendingOperators = List<AdminRecord>.from(data);
      });
    } catch (e) {
      debugPrint('Admin Pending Operators Fetch Error: $e');
    }
  }

  // 3. PENDING DRIVER INVITATIONS
  Future<void> _fetchPendingDriverInvites() async {
    try {
      List<dynamic> data;
      try {
        data = await _supabase
            .from('driver_invites')
            .select('''
              id,
              operator_id,
              driver_name,
              driver_email,
              license_number,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              allow_subroutes,
              has_iot_hardware
            ''')
            .eq('status', 'pending')
            .order('created_at', ascending: false);
      } catch (_) {
        data = await _supabase
            .from('driver_invites')
            .select('''
              id,
              operator_id,
              driver_name,
              driver_email,
              license_number,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              allow_subroutes
            ''')
            .eq('status', 'pending')
            .order('created_at', ascending: false);
      }

      if (!mounted) return;

      setState(() {
        _pendingDriverInvites = List<AdminRecord>.from(data);
      });
    } catch (e) {
      debugPrint('Admin Queue Fetch Error: $e');
    }
  }

  // SEARCH & FILTER DRIVERS
  void _filterDrivers() {
    if (!mounted) return;

    final query = _searchController.text.trim().toLowerCase();

    setState(() {
      _filteredDrivers = _allDrivers.where((driver) {
        final bool isActive = driver['is_active'] == true;
        if (_fleetStatusFilter == 'ONLINE' && !isActive) return false;
        if (_fleetStatusFilter == 'OFFLINE' && isActive) return false;

        if (query.isEmpty) return true;

        final driverName =
            driver['full_name']?.toString().toLowerCase() ?? '';
        final plateNumber =
            driver['jeep_plate_number']?.toString().toLowerCase() ?? '';
        final routeName =
            _getRouteDisplay(driver['route_code']?.toString()).toLowerCase();
        final opName =
            (_operatorNamesMap[driver['operator_id']?.toString() ?? ''] ?? '')
                .toLowerCase();

        return driverName.contains(query) ||
            plateNumber.contains(query) ||
            routeName.contains(query) ||
            opName.contains(query);
      }).toList();
    });
  }

  void _focusDriverOnMap(AdminRecord driver) {
    final dId = driver['driver_id']?.toString();
    final double? lat = _parseCoord(driver['latitude']);
    final double? lng = _parseCoord(driver['longitude']);

    setState(() {
      _focusedDriverId = dId;
      _currentTabIndex = 1;
    });

    if (lat != null && lng != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          _adminMapController.move(LatLng(lat, lng), 16.0);
        } catch (_) {}
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _accentAmber,
          content: Text(
            'No GPS ping recorded yet for ${driver['jeep_plate_number'] ?? driver['full_name']}.',
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      );
    }
  }

  // APPROVE / REJECT OPERATOR
  Future<void> _updateOperatorStatus(
    String operatorId,
    String newStatus,
  ) async {
    try {
      await _supabase
          .from('users')
          .update({'account_status': newStatus})
          .eq('id', operatorId);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Operator account $newStatus!',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          backgroundColor:
              newStatus == 'approved' ? const Color(0xFF15803D) : Colors.redAccent,
        ),
      );

      await _fetchPendingOperators();
    } catch (e) {
      debugPrint('Error updating operator: $e');
    }
  }

  // APPROVE / REJECT DRIVER INVITATION
  Future<void> _updateInviteStatus(
    AdminRecord invite,
    String newStatus,
  ) async {
    final inviteId = invite['id'];
    final driverEmail =
        invite['driver_email']?.toString().trim().toLowerCase() ?? '';
    final driverName = invite['driver_name']?.toString().trim() ?? 'Driver';
    final bool hasHardware = invite['has_iot_hardware'] == true;

    if (newStatus == 'rejected') {
      try {
        await _supabase
            .from('driver_invites')
            .update({'status': 'rejected'})
            .eq('id', inviteId);

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Driver invitation rejected.',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
        await _fetchPendingDriverInvites();
      } catch (e) {
        debugPrint('Error rejecting invite: $e');
      }
      return;
    }

    try {
      await _supabase
          .from('driver_invites')
          .update({'status': 'approved'})
          .eq('id', inviteId);

      final existingUser = await _supabase
          .from('users')
          .select('id')
          .ilike('email', driverEmail)
          .maybeSingle();

      final targetDriverId = existingUser?['id']?.toString();

      if (targetDriverId != null) {
        final userUpdate = <String, dynamic>{
          'full_name': driverName,
          'role': 'driver',
          'operator_id': invite['operator_id'],
          'license_number': invite['license_number'],
          'jeep_plate_number': invite['jeep_plate_number'],
          'designated_route_code':
              invite['designated_route_code'] ?? 'alfonso_olivarez',
          'max_capacity': invite['max_capacity'] ?? 16,
          'allow_subroutes': false,
          'has_iot_hardware': hasHardware,
          'account_status': 'approved',
        };

        try {
          await _supabase
              .from('users')
              .update(userUpdate)
              .eq('id', targetDriverId);
        } catch (_) {
          userUpdate.remove('has_iot_hardware');
          await _supabase
              .from('users')
              .update(userUpdate)
              .eq('id', targetDriverId);
        }

        final locationUpsert = <String, dynamic>{
          'driver_id': targetDriverId,
          'is_active': false,
          'route_code':
              invite['designated_route_code'] ?? 'alfonso_olivarez',
          'occupied_seats': 0,
          'max_capacity': invite['max_capacity'] ?? 16,
          'has_iot_hardware': hasHardware,
          'last_updated': DateTime.now().toIso8601String(),
        };

        try {
          await _supabase.from('driver_locations').upsert(locationUpsert);
        } catch (_) {
          locationUpsert.remove('has_iot_hardware');
          await _supabase.from('driver_locations').upsert(locationUpsert);
        }
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetDriverId != null
                ? 'Driver $driverName (${hasHardware ? "ESP32 Sensor" : "GPS Only"}) approved & added to fleet!'
                : 'Invite approved! $driverName can now sign up with their own password.',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          backgroundColor: const Color(0xFF15803D),
        ),
      );

      await _refreshAllData();
    } catch (e) {
      debugPrint('Error approving driver invitation: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Approval error: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  // DOCUMENT PREVIEW
  void _showDocumentPreview(
    String title,
    String storagePath,
  ) {
    final publicUrl = _supabase.storage
        .from('operator_documents')
        .getPublicUrl(storagePath);

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(
              color: _accentAmber,
              width: 1.5,
            ),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _accentAmber.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.verified_user_outlined,
                  color: _glowGold,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    color: _textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.maxFinite,
              height: 350,
              color: _inputSurface,
              child: Image.network(
                publicUrl,
                fit: BoxFit.contain,
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return const Center(
                    child: CircularProgressIndicator(color: _accentAmber),
                  );
                },
                errorBuilder: (context, error, stackTrace) {
                  return const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          size: 52,
                          color: Colors.white38,
                        ),
                        SizedBox(height: 10),
                        Text(
                          'Document image not found in storage.',
                          style: TextStyle(
                            color: _textSecondary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _accentAmber,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text(
                'CLOSE',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
            ),
          ],
        );
      },
    );
  }

  // ============================================================
  // MAIN DASHBOARD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return DoubleBackToExit(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: _bgObsidian,
          extendBody: true,

          // UNIFORM APPBAR (Matches OperatorDashboardScreen)
          appBar: AppBar(
            backgroundColor: _cardSurface,
            elevation: 0,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1.5),
              child: Container(
                height: 1.5,
                color: _accentAmber.withValues(alpha: 0.55),
              ),
            ),
            title: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _glowGold.withValues(alpha: 0.8),
                      width: 1.5,
                    ),
                    color: _inputSurface,
                  ),
                  child: const Icon(
                    Icons.admin_panel_settings_rounded,
                    color: _glowGold,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RichText(
                        text: const TextSpan(
                          children: [
                            TextSpan(
                              text: 'Geo',
                              style: TextStyle(
                                color: _textPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            TextSpan(
                              text: 'Jeep',
                              style: TextStyle(
                                color: _glowGold,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            TextSpan(
                              text: ' Admin',
                              style: TextStyle(
                                color: _textPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          const Text(
                            'Command Center',
                            style: TextStyle(
                              color: _textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: _accentMint,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: _accentMint.withValues(alpha: 0.65),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'LIVE',
                            style: TextStyle(
                              color: _accentMint,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh_rounded,
                    color: _glowGold, size: 26),
                tooltip: 'Refresh Data',
                onPressed: _refreshAllData,
              ),
              IconButton(
                icon: const Icon(Icons.logout_rounded,
                    color: _textSecondary, size: 25),
                tooltip: 'Log Out',
                onPressed: () => LogoutHelper.confirmAndLogout(context),
              ),
              const SizedBox(width: 4),
            ],
          ),

          // BOTTOM NAVIGATION BAR (4 Tabs: Fleet, Live Map, Ops, Invites)
          bottomNavigationBar: Container(
            decoration: BoxDecoration(
              color: _cardSurface,
              border: Border(
                top: BorderSide(
                  color: _accentAmber.withValues(alpha: 0.55),
                  width: 1.5,
                ),
              ),
            ),
            child: BottomNavigationBar(
              backgroundColor: _cardSurface,
              elevation: 0,
              currentIndex: _currentTabIndex,
              selectedItemColor: _glowGold,
              unselectedItemColor: _textSecondary.withValues(alpha: 0.6),
              selectedFontSize: 12.5,
              unselectedFontSize: 12,
              selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w800),
              unselectedLabelStyle:
                  const TextStyle(fontWeight: FontWeight.w600),
              type: BottomNavigationBarType.fixed,
              onTap: (index) {
                setState(() => _currentTabIndex = index);
              },
              items: [
                const BottomNavigationBarItem(
                  icon: Icon(Icons.directions_bus_filled_rounded),
                  label: 'Fleet',
                ),
                const BottomNavigationBarItem(
                  icon: Icon(Icons.map_rounded),
                  label: 'Live Map',
                ),
                BottomNavigationBarItem(
                  icon: Badge(
                    backgroundColor: Colors.redAccent,
                    label: Text(
                      '${_pendingOperators.length}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    isLabelVisible: _pendingOperators.isNotEmpty,
                    child: const Icon(Icons.business_rounded),
                  ),
                  label: 'Operators',
                ),
                BottomNavigationBarItem(
                  icon: Badge(
                    backgroundColor: Colors.redAccent,
                    label: Text(
                      '${_pendingDriverInvites.length}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    isLabelVisible: _pendingDriverInvites.isNotEmpty,
                    child: const Icon(Icons.verified_user_rounded),
                  ),
                  label: 'Invites',
                ),
              ],
            ),
          ),

          // UNIFORM DARK OBSIDIAN BODY
          body: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(
                    color: _accentAmber,
                    strokeWidth: 3.5,
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _refreshAllData,
                  color: _accentAmber,
                  backgroundColor: _cardSurface,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStatisticsCards(),
                        const SizedBox(height: 16),
                        Expanded(
                          child: _buildSelectedTab(),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildStatisticsCards() {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _currentTabIndex = 1),
            child: _buildStatCard(
              label: 'Active Jeeps',
              count: _activeCount,
              icon: Icons.directions_bus_filled_rounded,
              color: _accentMint,
              isHighlighted: true,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _currentTabIndex = 2),
            child: _buildStatCard(
              label: 'Pending Ops',
              count: _pendingOperators.length,
              icon: Icons.business_rounded,
              color: _accentBlue,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _currentTabIndex = 3),
            child: _buildStatCard(
              label: 'Pending Drivers',
              count: _pendingDriverInvites.length,
              icon: Icons.person_search_rounded,
              color: _glowGold,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard({
    required String label,
    required int count,
    required IconData icon,
    required Color color,
    bool isHighlighted = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      decoration: BoxDecoration(
        color: isHighlighted ? _accentAmber : _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isHighlighted
              ? _glowGold
              : _accentAmber.withValues(alpha: 0.65),
          width: 1.5,
        ),
        boxShadow: isHighlighted
            ? [
                BoxShadow(
                  color: _accentAmber.withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 24,
            color: isHighlighted ? Colors.white : color,
          ),
          const SizedBox(height: 6),
          Text(
            '$count',
            style: TextStyle(
              color: isHighlighted ? Colors.white : color,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                color: isHighlighted ? Colors.white : _textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedTab() {
    switch (_currentTabIndex) {
      case 1:
        return _buildAdminFleetMapTab();
      case 2:
        return _buildOperatorAuditsTab();
      case 3:
        return _buildDriverInvitesTab();
      default:
        return _buildFleetTabUI();
    }
  }

  Widget _buildSectionHeader(IconData icon, String title, {Widget? trailing}) {
    return Row(
      children: [
        Container(
          width: 4.5,
          height: 20,
          decoration: BoxDecoration(
            color: _glowGold,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 9),
        Icon(icon, color: _glowGold, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: _textPrimary,
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }

  Widget _buildHardwareBadge(bool hasHardware) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: hasHardware
            ? _accentBlue.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasHardware ? _accentBlue : Colors.white30,
          width: 1.2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasHardware ? Icons.sensors_rounded : Icons.smartphone_rounded,
            size: 14,
            color: hasHardware ? _accentBlue : _textSecondary,
          ),
          const SizedBox(width: 5),
          Text(
            hasHardware ? 'ESP32 SENSOR' : 'GPS ONLY',
            style: TextStyle(
              color: hasHardware ? _accentBlue : _textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TAB 0: FLEET ROSTER
  // ============================================================

  Widget _buildFleetTabUI() {
    final int offlineCount =
        (_allDrivers.length - _activeCount).clamp(0, _allDrivers.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchController,
          style: const TextStyle(
            color: _textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w500,
          ),
          cursorColor: _glowGold,
          decoration: InputDecoration(
            hintText: 'Search driver, plate number, route, or operator...',
            hintStyle: TextStyle(
              color: _textSecondary.withValues(alpha: 0.55),
              fontSize: 14.5,
            ),
            prefixIcon:
                const Icon(Icons.search_rounded, color: _glowGold, size: 24),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: _textSecondary,
                      size: 20,
                    ),
                    onPressed: () => _searchController.clear(),
                  )
                : null,
            filled: true,
            fillColor: _cardSurface,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(
                color: _accentAmber.withValues(alpha: 0.55),
                width: 1.3,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: _glowGold, width: 1.6),
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildFleetFilterChip('ALL', 'All (${_allDrivers.length})'),
              const SizedBox(width: 8),
              _buildFleetFilterChip('ONLINE', 'On Duty ($_activeCount)'),
              const SizedBox(width: 8),
              _buildFleetFilterChip('OFFLINE', 'Off Duty ($offlineCount)'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildSectionHeader(
          Icons.directions_bus_rounded,
          'Fleet Operations',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _accentAmber.withValues(alpha: 0.55),
              ),
            ),
            child: Text(
              '$_activeCount LIVE • ${_allDrivers.length} TOTAL',
              style: const TextStyle(
                color: _glowGold,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _filteredDrivers.isEmpty
              ? Center(
                  child: Text(
                    'No operational drivers found.',
                    style: TextStyle(
                      color: _textSecondary.withValues(alpha: 0.7),
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 110),
                  itemCount: _filteredDrivers.length,
                  itemBuilder: (context, index) {
                    return _buildDriverCard(_filteredDrivers[index]);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFleetFilterChip(String code, String label) {
    final bool selected = _fleetStatusFilter == code;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : _textSecondary,
          fontSize: 13.5,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      selected: selected,
      selectedColor: _accentAmber,
      backgroundColor: _cardSurface,
      side: BorderSide(
        color: selected ? _glowGold : _accentAmber.withValues(alpha: 0.55),
        width: 1.3,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onSelected: (_) {
        setState(() => _fleetStatusFilter = code);
        _filterDrivers();
      },
    );
  }

  Widget _buildDriverCard(AdminRecord driver) {
    final bool isActive = driver['is_active'] == true;
    final bool hasHardware = driver['has_iot_hardware'] == true;
    final String driverName =
        driver['full_name']?.toString() ?? 'Driver Profile';
    final String plateNumber =
        driver['jeep_plate_number']?.toString() ?? 'Pending Setup';
    final String routeDisplay =
        _getRouteDisplay(driver['route_code']?.toString());
    final String opName =
        _operatorNamesMap[driver['operator_id']?.toString() ?? ''] ?? '';
    final int occupied = (driver['occupied_seats'] as num?)?.toInt() ?? 0;
    final int capacity = (driver['max_capacity'] as num?)?.toInt() ?? 16;
    final double speedKmh = (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final bool hasGps = _parseCoord(driver['latitude']) != null &&
        _parseCoord(driver['longitude']) != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive
              ? _accentMint.withValues(alpha: 0.75)
              : _accentAmber.withValues(alpha: 0.55),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black45,
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _inputSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isActive ? _accentMint : _glowGold,
                    width: 1.4,
                  ),
                ),
                child: Icon(
                  Icons.directions_bus_filled_rounded,
                  color: isActive ? _accentMint : _glowGold,
                  size: 28,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      driverName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _textPrimary,
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Plate: $plateNumber',
                      style: const TextStyle(
                        color: _glowGold,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (opName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Operator: $opName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _textSecondary.withValues(alpha: 0.8),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: isActive
                      ? _accentMint.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isActive ? _accentMint : Colors.white30,
                    width: 1.3,
                  ),
                ),
                child: Text(
                  isActive ? 'ON DUTY' : 'OFF DUTY',
                  style: TextStyle(
                    color: isActive ? _accentMint : _textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Telemetry & Hardware Badges
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildHardwareBadge(hasHardware),
              if (isActive)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: Colors.tealAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.tealAccent, width: 1.2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.speed_rounded,
                          size: 14, color: Colors.tealAccent),
                      const SizedBox(width: 4),
                      Text(
                        '${speedKmh.toStringAsFixed(1)} km/h • $occupied/$capacity seats',
                        style: const TextStyle(
                          color: Colors.tealAccent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          Divider(height: 22, color: Colors.white.withValues(alpha: 0.12)),

          Row(
            children: [
              const Icon(Icons.swap_horiz_rounded, size: 20, color: _glowGold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  routeDisplay,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: hasGps ? _accentMint : _textSecondary,
                  side: BorderSide(
                    color: hasGps
                        ? _accentMint.withValues(alpha: 0.8)
                        : Colors.white24,
                    width: 1.3,
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.my_location_rounded, size: 16),
                label: Text(
                  hasGps ? 'Track on Map' : 'No GPS',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: () => _focusDriverOnMap(driver),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TAB 1: LIVE FLEET GPS MAP (ALL UNITS ACROSS OPERATORS)
  // ============================================================

  Widget _buildAdminFleetMapTab() {
    final driversWithLocation = _allDrivers.where((d) {
      return _parseCoord(d['latitude']) != null &&
          _parseCoord(d['longitude']) != null;
    }).toList();

    AdminRecord? selectedDriver;
    if (driversWithLocation.isNotEmpty) {
      selectedDriver = driversWithLocation.firstWhere(
        (d) => d['driver_id']?.toString() == _focusedDriverId,
        orElse: () => driversWithLocation.first,
      );
    }

    final LatLng initialCenter = selectedDriver != null
        ? LatLng(
            _parseCoord(selectedDriver['latitude'])!,
            _parseCoord(selectedDriver['longitude'])!,
          )
        : _defaultMapCenter;

    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        _buildSectionHeader(
          Icons.map_rounded,
          'Live Fleet Location Tracker',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _accentMint.withValues(alpha: 0.55),
              ),
            ),
            child: Text(
              '${driversWithLocation.length}/${_allDrivers.length} GPS PINNED',
              style: const TextStyle(
                color: _accentMint,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Interactive OpenStreetMap Container
        Container(
          height: 360,
          decoration: BoxDecoration(
            color: _cardSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _accentAmber.withValues(alpha: 0.7),
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              FlutterMap(
                mapController: _adminMapController,
                options: MapOptions(
                  initialCenter: initialCenter,
                  initialZoom: 13.0,
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.geojeeps.tracker',
                  ),
                  MarkerLayer(
                    markers: driversWithLocation.map((driver) {
                      final dId = driver['driver_id'].toString();
                      final lat = _parseCoord(driver['latitude'])!;
                      final lng = _parseCoord(driver['longitude'])!;
                      final bool isActive = driver['is_active'] == true;
                      final double speed =
                          (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
                      final bool isOverspeed = isActive && speed > 60.0;
                      final bool isSelected =
                          selectedDriver?['driver_id']?.toString() == dId;
                      final String plate =
                          driver['jeep_plate_number']?.toString() ?? 'UNIT';

                      final Color markerColor = isOverspeed
                          ? Colors.redAccent
                          : (isActive ? _accentMint : _glowGold);

                      return Marker(
                        point: LatLng(lat, lng),
                        width: 116,
                        height: 68,
                        child: GestureDetector(
                          onTap: () {
                            setState(() => _focusedDriverId = dId);
                            _adminMapController.move(LatLng(lat, lng), 16.0);
                          },
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: _bgObsidian.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: markerColor,
                                    width: isSelected ? 2 : 1.3,
                                  ),
                                ),
                                child: Text(
                                  plate,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: markerColor,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: markerColor,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _bgObsidian,
                                    width: 2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: markerColor.withValues(alpha: 0.5),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.directions_bus_filled_rounded,
                                  size: 18,
                                  color: _bgObsidian,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),

              // Map Legend Overlay
              Positioned(
                top: 10,
                left: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: _bgObsidian.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 10, color: _accentMint),
                      SizedBox(width: 5),
                      Text(
                        'On Duty',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 12),
                      Icon(Icons.circle, size: 10, color: _glowGold),
                      SizedBox(width: 5),
                      Text(
                        'Last Known',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Quick Fleet Unit Chips
        if (_allDrivers.isNotEmpty) ...[
          const Text(
            'Select Unit to Locate:',
            style: TextStyle(
              color: _textSecondary,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _allDrivers.map((driver) {
                final dId = driver['driver_id'].toString();
                final plate =
                    driver['jeep_plate_number']?.toString() ?? 'No Plate';
                final bool isSelected =
                    selectedDriver?['driver_id']?.toString() == dId;
                final bool isActive = driver['is_active'] == true;

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(
                      Icons.directions_bus_rounded,
                      size: 16,
                      color: isSelected
                          ? Colors.white
                          : (isActive ? _accentMint : _glowGold),
                    ),
                    label: Text(
                      plate,
                      style: TextStyle(
                        color: isSelected ? Colors.white : _textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    selected: isSelected,
                    selectedColor: _accentAmber,
                    backgroundColor: _cardSurface,
                    side: BorderSide(
                      color: isSelected
                          ? _glowGold
                          : _accentAmber.withValues(alpha: 0.5),
                    ),
                    onSelected: (_) => _focusDriverOnMap(driver),
                  ),
                );
              }).toList(),
            ),
          ),
        ],

        const SizedBox(height: 14),

        // Selected Vehicle Telemetry Card
        if (selectedDriver != null)
          _buildSelectedVehicleCard(selectedDriver)
        else
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _accentAmber.withValues(alpha: 0.55),
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.gps_off_rounded, color: _glowGold, size: 28),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No GPS coordinates recorded yet. Once any fleet driver goes ON DUTY, their live jeepney position will appear here.',
                    style: TextStyle(
                      color: _textSecondary,
                      fontSize: 14.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSelectedVehicleCard(AdminRecord driver) {
    final bool isActive = driver['is_active'] == true;
    final String plate = driver['jeep_plate_number'] ?? 'No Plate';
    final String name = driver['full_name'] ?? 'Driver';
    final String routeDisplay =
        _getRouteDisplay(driver['route_code']?.toString());
    final String opName =
        _operatorNamesMap[driver['operator_id']?.toString() ?? ''] ??
            'Unassigned Operator';
    final double? lat = _parseCoord(driver['latitude']);
    final double? lng = _parseCoord(driver['longitude']);
    final double speed = (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final int occupied = (driver['occupied_seats'] as num?)?.toInt() ?? 0;
    final int capacity = (driver['max_capacity'] as num?)?.toInt() ?? 16;
    final String lastPing = _formatRelativeTime(driver['last_ping']);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive
              ? _accentMint.withValues(alpha: 0.75)
              : _glowGold.withValues(alpha: 0.65),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_searching_rounded,
                  color: _glowGold, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$plate • $name',
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                isActive ? 'LIVE GPS' : 'LAST SEEN: $lastPing',
                style: TextStyle(
                  color: isActive ? _accentMint : _glowGold,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Route: $routeDisplay  •  Operator: $opName',
            style: const TextStyle(
              color: _textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            lat != null && lng != null
                ? 'Coordinates: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}'
                : 'Coordinates: Unavailable',
            style: const TextStyle(
              color: _textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Speed: ${speed.toStringAsFixed(1)} km/h  •  Passenger Load: $occupied / $capacity seats',
            style: const TextStyle(
              color: _textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TAB 2: OPERATOR AUDITS
  // ============================================================

  Widget _buildOperatorAuditsTab() {
    if (_pendingOperators.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _accentAmber.withValues(alpha: 0.45),
              width: 1.4,
            ),
          ),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_outlined, size: 54, color: _glowGold),
              SizedBox(height: 12),
              Text(
                'No pending operator accounts requiring verification.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          Icons.fact_check_rounded,
          'Operator Franchise Verification Queue',
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 110),
            itemCount: _pendingOperators.length,
            itemBuilder: (context, index) {
              final op = _pendingOperators[index];
              final opId = op['id'].toString();

              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.65),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            op['full_name'] ?? 'Operator Name',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 18,
                              color: _textPrimary,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _accentAmber.withValues(alpha: 0.24),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: _glowGold, width: 1.2),
                          ),
                          child: Text(
                            op['account_status']?.toString().toUpperCase() ??
                                'PENDING',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: _glowGold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Email: ${op['email'] ?? 'Not set'}',
                      style: const TextStyle(
                        color: _textSecondary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Cooperative / Business: ${op['business_name'] ?? 'None'}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: _glowGold,
                      ),
                    ),
                    Divider(
                      height: 24,
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _textPrimary,
                              backgroundColor: _inputSurface,
                              side: BorderSide(
                                color: _accentAmber.withValues(alpha: 0.6),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(
                              Icons.description_outlined,
                              size: 18,
                              color: _glowGold,
                            ),
                            label: const Text(
                              'Permit / Franchise',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () {
                              _showDocumentPreview(
                                'Franchise / Permit',
                                'permits/${opId}_permit.jpg',
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _textPrimary,
                              backgroundColor: _inputSurface,
                              side: BorderSide(
                                color: _accentAmber.withValues(alpha: 0.6),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(
                              Icons.badge_outlined,
                              size: 18,
                              color: _glowGold,
                            ),
                            label: const Text(
                              'Operator ID',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () {
                              _showDocumentPreview(
                                'Operator ID',
                                'operator_ids/${opId}_auth_id.jpg',
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            _updateOperatorStatus(opId, 'rejected');
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                          ),
                          child: const Text(
                            'REJECT',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          onPressed: () {
                            _updateOperatorStatus(opId, 'approved');
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accentAmber,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'APPROVE OPERATOR',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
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
    );
  }

  // ============================================================
  // TAB 3: DRIVER INVITATIONS
  // ============================================================

  Widget _buildDriverInvitesTab() {
    if (_pendingDriverInvites.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _accentAmber.withValues(alpha: 0.45),
              width: 1.4,
            ),
          ),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.how_to_reg_outlined, size: 54, color: _glowGold),
              SizedBox(height: 12),
              Text(
                'No pending driver invitations found.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          Icons.verified_user_rounded,
          'Driver Invites Verification Queue',
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 110),
            itemCount: _pendingDriverInvites.length,
            itemBuilder: (context, index) {
              final invite = _pendingDriverInvites[index];
              final bool hasHardware = invite['has_iot_hardware'] == true;
              final routeDisplay =
                  _getRouteDisplay(invite['designated_route_code']?.toString());

              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.65),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            invite['driver_name'] ?? 'Driver Name',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 18,
                              color: _textPrimary,
                            ),
                          ),
                        ),
                        _buildHardwareBadge(hasHardware),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Email: ${invite['driver_email'] ?? 'Not set'}',
                      style: const TextStyle(
                        color: _textSecondary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'License: ${invite['license_number'] ?? 'N/A'}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: _textPrimary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            'Plate: ${invite['jeep_plate_number'] ?? 'N/A'}',
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: _glowGold,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Route: $routeDisplay (${invite['max_capacity'] ?? 16} seats)',
                      style: const TextStyle(
                        fontSize: 14,
                        color: _accentMint,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            _updateInviteStatus(invite, 'rejected');
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                          ),
                          child: const Text(
                            'REJECT',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          onPressed: () {
                            _updateInviteStatus(invite, 'approved');
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _accentAmber,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'APPROVE',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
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
    );
  }
}