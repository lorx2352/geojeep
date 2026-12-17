import 'dart:async';
import 'dart:convert';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'double_back_exit.dart';
import 'logout_helper.dart';

class DriverScreen extends StatefulWidget {
  final String driverId;

  const DriverScreen({super.key, required this.driverId});

  @override
  State<DriverScreen> createState() => _DriverScreenState();
}

class _DriverScreenState extends State<DriverScreen> {
  // GeoJeep High-Contrast Dark Obsidian & Amber Palette (Outdoor Sunlight Readable)
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _inputSurface = Color(0xFF222834);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);

  // GeoJeep ESP32 BLE Service & Characteristic UUIDs
  static const String _esp32DeviceName = 'GeoJeep-ESP32';
  static final Guid _serviceUuid =
      Guid('4fafc201-1fb5-459e-8fcc-c5c9c331914b');
  static final Guid _seatCharUuid =
      Guid('beb5483e-36e1-4688-b7f5-ea07361b26a8');

  // Terminal fallback coordinates if starting duty indoors without a quick satellite fix
  static const Map<String, (double, double)> _routeOriginCoords = {
    'alfonso_olivarez': (14.129731, 120.860884),
    'indang_olivarez': (14.197066, 120.877679),
  };

  // Near real-time ~1s interval so coordinates, speed, and battery stay responsive
  static const Duration _gpsUpsertMinInterval = Duration(milliseconds: 1000);

  bool _isDriving = false;
  bool _isLoading = true;
  bool _isStartingDuty = false;
  bool _isUpdatingSeats = false;
  bool _hasIotHardware = false;

  // Phone Battery Monitoring State
  final Battery _battery = Battery();
  StreamSubscription<BatteryState>? _batteryStateSub;
  Timer? _batteryPollTimer;
  int? _batteryLevel;
  BatteryState _batteryState = BatteryState.unknown;
  bool _lowBattery20AlertShown = false;
  bool _criticalBattery10AlertShown = false;

  // BLE State
  BluetoothDevice? _connectedEsp32;
  BluetoothCharacteristic? _seatCharacteristic;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connStateSub;
  StreamSubscription<List<int>>? _bleNotifySub;
  bool _isBleScanning = false;
  bool _isBleConnected = false;

  Position? _lastPosition;
  DateTime? _lastLocationSyncAt;
  StreamSubscription<Position>? _positionStream;
  RealtimeChannel? _driverProfileChannel;
  final _supabase = Supabase.instance.client;

  int _occupiedSeats = 0;
  int _maxCapacity = 16;

  // Single locked bidirectional route & trip direction ("outbound" vs "return")
  String _assignedRouteCode = 'alfonso_olivarez';
  String _assignedRouteName = 'Alfonso ⇄ Olivarez';
  bool _isReturnTrip = false;
  String? _assignedOperatorId;
  String? _assignedPlateNumber;
  String? _driverName;
  String? _assignmentError;

  bool get _requiresEsp32Connection => _hasIotHardware && !_isBleConnected;

  bool get _isCharging =>
      _batteryState == BatteryState.charging ||
      _batteryState == BatteryState.full;

  bool get _isLowBattery =>
      _batteryLevel != null && _batteryLevel! <= 20 && !_isCharging;

  double get _currentSpeedKmh {
    final pos = _lastPosition;
    if (pos == null || !pos.speed.isFinite || pos.speed <= 0.2) return 0.0;
    return double.parse((pos.speed * 3.6).toStringAsFixed(1));
  }

  @override
  void initState() {
    super.initState();
    _initBatteryMonitoring();
    _loadDriverDesignationAndSync();
    _listenToDriverProfileChanges();
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    _batteryStateSub?.cancel();
    _batteryPollTimer?.cancel();
    _scanSub?.cancel();
    _connStateSub?.cancel();
    _bleNotifySub?.cancel();
    _connectedEsp32?.disconnect();
    if (_driverProfileChannel != null) {
      _supabase.removeChannel(_driverProfileChannel!);
    }
    super.dispose();
  }

  // ============================================================
  // PHONE BATTERY MONITORING & LOW-BATTERY ALERTS
  // ============================================================

  Future<void> _initBatteryMonitoring() async {
    await _refreshBatteryStatus(syncToBackend: false);

    _batteryStateSub = _battery.onBatteryStateChanged.listen((state) {
      if (!mounted) return;
      _refreshBatteryStatus(syncToBackend: true);
    });

    _batteryPollTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _refreshBatteryStatus(syncToBackend: true),
    );
  }

  Future<void> _refreshBatteryStatus({bool syncToBackend = true}) async {
    try {
      final level = await _battery.batteryLevel;
      final state = await _battery.batteryState;
      if (!mounted) return;

      final previousLevel = _batteryLevel;
      final previousState = _batteryState;

      setState(() {
        _batteryLevel = level;
        _batteryState = state;
      });

      _evaluateBatteryAlerts(level, state);

      if (syncToBackend &&
          (previousLevel != level || previousState != state)) {
        await _upsertTelemetryTables(
          isActive: _isDriving,
          occupiedSeats: _occupiedSeats,
        );
      }
    } catch (e) {
      debugPrint('Battery read skipped: $e');
    }
  }

  void _evaluateBatteryAlerts(int level, BatteryState state) {
    final charging =
        state == BatteryState.charging || state == BatteryState.full;

    if (charging || level > 20) {
      _lowBattery20AlertShown = false;
      _criticalBattery10AlertShown = false;
      return;
    }

    if (!mounted) return;

    if (level <= 10 && !_criticalBattery10AlertShown) {
      _criticalBattery10AlertShown = true;
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          duration: const Duration(seconds: 6),
          content: Row(
            children: [
              const Icon(Icons.battery_alert_rounded,
                  color: Colors.white, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'CRITICAL BATTERY ($level%): Plug in your charger now so live GPS tracking does not stop!',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (level <= 20 && !_lowBattery20AlertShown) {
      _lowBattery20AlertShown = true;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB45309),
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              const Icon(Icons.battery_2_bar_rounded,
                  color: Colors.white, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Low Phone Battery ($level%): Please connect a charger while on duty.',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
  }

  // ============================================================
  // BIDIRECTIONAL ROUTE & COORDINATE HELPERS
  // ============================================================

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

  bool _isExcludedRoute(String routeCode, [String routeName = '']) {
    final combined = '${routeCode}_$routeName'.toLowerCase();
    return combined.contains('mendez') ||
        combined.contains('peoples_park') ||
        combined.contains('people');
  }

  String _sanitizeRouteCode(String rawCode) {
    final normalized = _normalizeRouteCode(rawCode);
    if (normalized.isEmpty || _isExcludedRoute(normalized)) {
      return 'alfonso_olivarez';
    }
    return normalized;
  }

  bool _isValidCoord(double? lat, double? lng) {
    return lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        !lat.isNaN &&
        !lng.isNaN &&
        lat >= -90.0 &&
        lat <= 90.0 &&
        lng >= -180.0 &&
        lng <= 180.0 &&
        (lat != 0.0 || lng != 0.0);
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

  String _formatFallbackRouteCode(String code) {
    if (code == 'alfonso_olivarez') return 'Alfonso ⇄ Olivarez';
    if (code == 'indang_olivarez') return 'Indang ⇄ Olivarez';

    final parts = code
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

  (String, String) _getTerminals() {
    final parts = _assignedRouteName
        .replaceAll('⇄', '|')
        .replaceAll('↔', '|')
        .replaceAll('<->', '|')
        .replaceAll(' - ', '|')
        .split('|')
        .map((s) => s.trim())
        .toList();
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return (parts[0], parts[1]);
    }
    return (_assignedRouteName, _assignedRouteName);
  }

  String _getActiveDirectionLabel() {
    final (origin, dest) = _getTerminals();
    if (origin == dest) return _assignedRouteName;
    return _isReturnTrip ? '$dest → $origin' : '$origin → $dest';
  }

  Future<void> _toggleCorridorDirection() async {
    setState(() => _isReturnTrip = !_isReturnTrip);
    HapticFeedback.selectionClick();
    await _updateDriverStatus(_isDriving);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _cardSurface,
          duration: const Duration(seconds: 2),
          content: Text(
            'Bound switched: ${_getActiveDirectionLabel()}',
            style: const TextStyle(
              color: _glowGold,
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
  }

  // ============================================================
  // BLE SCAN, CONNECT & LIVE TELEMETRY HANDLERS
  // ============================================================

  Future<void> _connectToEsp32Ble() async {
    if (_isBleScanning || !_hasIotHardware) return;

    if (_isBleConnected && _connectedEsp32 != null) {
      await _disconnectEsp32Ble();
      return;
    }

    try {
      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: Colors.redAccent,
              content: Text(
                'Please turn ON Bluetooth on your phone first.',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
              ),
            ),
          );
        }
        return;
      }

      setState(() => _isBleScanning = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _cardSurface,
            duration: const Duration(seconds: 2),
            content: const Text(
              'Scanning for GeoJeep-ESP32 via BLE...',
              style: TextStyle(
                color: _glowGold,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }

      await _scanSub?.cancel();
      bool deviceFound = false;

      _scanSub = FlutterBluePlus.scanResults.listen((results) async {
        for (final r in results) {
          final advName = r.advertisementData.advName;
          final platformName = r.device.platformName;
          final matchesService =
              r.advertisementData.serviceUuids.contains(_serviceUuid);

          if (!deviceFound &&
              (advName == _esp32DeviceName ||
                  platformName == _esp32DeviceName ||
                  matchesService)) {
            deviceFound = true;
            await FlutterBluePlus.stopScan();
            await _setupBleDeviceConnection(r.device);
            break;
          }
        }
      });

      await FlutterBluePlus.startScan(
        withServices: [_serviceUuid],
        timeout: const Duration(seconds: 8),
      );

      if (!deviceFound && mounted) {
        await FlutterBluePlus.startScan(timeout: const Duration(seconds: 6));
      }

      if (!deviceFound && mounted) {
        setState(() => _isBleScanning = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text(
              'GeoJeep-ESP32 not found. Check ESP32 power and try again.',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('BLE Scan Error: $e');
      if (mounted) {
        setState(() => _isBleScanning = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              'BLE Error: $e',
              style: const TextStyle(fontSize: 15.5),
            ),
          ),
        );
      }
    }
  }

  Future<void> _setupBleDeviceConnection(BluetoothDevice device) async {
    try {
      await device.connect(
          autoConnect: false, timeout: const Duration(seconds: 8));

      _connStateSub?.cancel();
      _connStateSub = device.connectionState.listen((state) async {
        if (!mounted) return;
        if (state == BluetoothConnectionState.disconnected) {
          final wasDriving = _isDriving;
          if (wasDriving) {
            _positionStream?.cancel();
            _positionStream = null;
            await _updateDriverStatus(false, notifyOperator: true);
          }
          if (!mounted) return;
          setState(() {
            _isBleConnected = false;
            _isBleScanning = false;
            _seatCharacteristic = null;
            if (wasDriving) {
              _isDriving = false;
            }
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.redAccent,
              content: Text(
                wasDriving
                    ? 'ESP32 BLE disconnected. Duty paused—reconnect ESP32 to resume.'
                    : 'ESP32 BLE disconnected.',
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }
      });

      final services = await device.discoverServices();
      BluetoothCharacteristic? targetChar;

      for (final s in services) {
        if (s.uuid == _serviceUuid) {
          for (final c in s.characteristics) {
            if (c.uuid == _seatCharUuid) {
              targetChar = c;
              break;
            }
          }
        }
      }

      if (targetChar == null) {
        await device.disconnect();
        throw Exception('GeoJeep seat characteristic not found on ESP32.');
      }

      await targetChar.setNotifyValue(true);
      _bleNotifySub?.cancel();
      _bleNotifySub = targetChar.onValueReceived.listen((bytes) {
        _handleIncomingBlePayload(bytes);
      });

      final initialBytes = await targetChar.read();
      _handleIncomingBlePayload(initialBytes);

      if (mounted) {
        setState(() {
          _connectedEsp32 = device;
          _seatCharacteristic = targetChar;
          _isBleConnected = true;
          _isBleScanning = false;
        });

        HapticFeedback.mediumImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF15803D),
            content: Text(
              'Connected to GeoJeep-ESP32 via BLE! You can now START DUTY.',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('BLE Connection Setup Error: $e');
      if (mounted) {
        setState(() {
          _isBleConnected = false;
          _isBleScanning = false;
        });
      }
    }
  }

  Future<void> _disconnectEsp32Ble() async {
    await _bleNotifySub?.cancel();
    await _connStateSub?.cancel();
    await _connectedEsp32?.disconnect();
    if (_isDriving && _hasIotHardware) {
      _positionStream?.cancel();
      _positionStream = null;
      await _updateDriverStatus(false, notifyOperator: true);
    }
    if (mounted) {
      setState(() {
        _connectedEsp32 = null;
        _seatCharacteristic = null;
        _isBleConnected = false;
        _isBleScanning = false;
        if (_hasIotHardware) {
          _isDriving = false;
        }
      });
    }
  }

  void _handleIncomingBlePayload(List<int> bytes) {
    if (bytes.isEmpty) return;
    int? parsedCount;

    final rawString = utf8.decode(bytes, allowMalformed: true).trim();
    parsedCount = int.tryParse(rawString);
    parsedCount ??= bytes.first;

    final clamped = parsedCount.clamp(0, _maxCapacity);
    if (mounted && clamped != _occupiedSeats) {
      setState(() => _occupiedSeats = clamped);
      _syncSeatCountToSupabase(clamped);
    }
  }

  Future<void> _writeSeatCountToEsp32(int count) async {
    if (!_isBleConnected || _seatCharacteristic == null) return;
    try {
      await _seatCharacteristic!.write(
        utf8.encode(count.toString()),
        withoutResponse: false,
      );
    } catch (e) {
      debugPrint('Failed to write seat sync to ESP32: $e');
    }
  }

  Future<void> _notifyOperatorOffDuty() async {
    String? operatorId = _assignedOperatorId?.trim();
    String driverLabel = (_driverName != null && _driverName!.trim().isNotEmpty)
        ? _driverName!.trim()
        : 'Driver';
    String? plateNumber = _assignedPlateNumber?.trim();

    if (operatorId == null || operatorId.isEmpty) {
      try {
        final profile = await _supabase
            .from('users')
            .select('operator_id, full_name, jeep_plate_number')
            .eq('id', widget.driverId)
            .maybeSingle();
        if (profile != null) {
          operatorId = profile['operator_id']?.toString().trim();
          final fetchedName = profile['full_name']?.toString().trim();
          if (fetchedName != null && fetchedName.isNotEmpty) {
            driverLabel = fetchedName;
          }
          final fetchedPlate = profile['jeep_plate_number']?.toString().trim();
          if (fetchedPlate != null && fetchedPlate.isNotEmpty) {
            plateNumber = fetchedPlate;
          }
        }
      } catch (e) {
        debugPrint('Driver operator lookup fallback error: $e');
      }
    }

    if (operatorId == null || operatorId.isEmpty) {
      debugPrint('Cannot send off-duty alert: operator_id is missing.');
      return;
    }

    final plateLabel =
        (plateNumber != null && plateNumber.isNotEmpty) ? ' ($plateNumber)' : '';
    final cleanRouteCode = _sanitizeRouteCode(_assignedRouteCode);
    final alertMessage = '$driverLabel$plateLabel went OFF DUTY.';

    Position? coordSource = _lastPosition;
    if (coordSource == null ||
        !_isValidCoord(coordSource.latitude, coordSource.longitude)) {
      coordSource = await _acquireBestInitialPosition();
      if (coordSource != null &&
          _isValidCoord(coordSource.latitude, coordSource.longitude)) {
        _lastPosition = coordSource;
      }
    }

    final double? offDutyLat = (coordSource != null &&
            _isValidCoord(coordSource.latitude, coordSource.longitude))
        ? coordSource.latitude
        : null;
    final double? offDutyLng = (coordSource != null &&
            _isValidCoord(coordSource.latitude, coordSource.longitude))
        ? coordSource.longitude
        : null;

    try {
      await _supabase.from('operator_notifications').insert({
        'operator_id': operatorId,
        'driver_id': widget.driverId,
        'driver_name': driverLabel,
        'jeep_plate_number': plateNumber,
        'route_code': cleanRouteCode,
        'event_type': 'driver_off_duty',
        'message': alertMessage,
        'latitude': offDutyLat,
        'longitude': offDutyLng,
        'is_read': false,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (e) {
      debugPrint('Primary off-duty notification insert error: $e');
      try {
        await _supabase.from('operator_notifications').insert({
          'operator_id': operatorId,
          'driver_id': widget.driverId,
          'driver_name': driverLabel,
          'jeep_plate_number': plateNumber,
          'route_code': cleanRouteCode,
          'event_type': 'driver_off_duty',
          'message': alertMessage,
          'latitude': offDutyLat,
          'longitude': offDutyLng,
          'is_read': false,
        });
      } catch (fallbackErr) {
        debugPrint('Fallback off-duty notification insert error: $fallbackErr');
      }
    }
  }

  Future<void> _upsertTelemetryTables({
    required bool isActive,
    required int occupiedSeats,
    Position? position,
  }) async {
    if (position != null &&
        _isValidCoord(position.latitude, position.longitude)) {
      _lastPosition = position;
    }

    final fallback =
        _routeOriginCoords[_sanitizeRouteCode(_assignedRouteCode)] ??
            (14.129731, 120.860884);

    final bool hasValidLastPos = _lastPosition != null &&
        _isValidCoord(_lastPosition!.latitude, _lastPosition!.longitude);

    final double lat = hasValidLastPos ? _lastPosition!.latitude : fallback.$1;
    final double lng = hasValidLastPos ? _lastPosition!.longitude : fallback.$2;

    final nowUtc = DateTime.now().toUtc();
    final nowIso = nowUtc.toIso8601String();
    final dir = _isReturnTrip ? 'return' : 'outbound';
    final cleanRouteCode = _sanitizeRouteCode(_assignedRouteCode);

    final double speedMps = (hasValidLastPos &&
            _lastPosition!.speed.isFinite &&
            _lastPosition!.speed > 0.2)
        ? _lastPosition!.speed
        : 0.0;
    final double speedKmh = _currentSpeedKmh;

    final sessionPayload = <String, dynamic>{
      'driver_id': widget.driverId,
      'duty_status': isActive ? 'on_duty' : 'off_duty',
      'route_code': cleanRouteCode,
      'occupied_seats': occupiedSeats,
      'max_capacity': _maxCapacity,
      'last_updated': nowIso,
      'latitude': lat,
      'longitude': lng,
      'heading': hasValidLastPos ? _lastPosition!.heading : 0.0,
      'speed': speedMps,
      'speed_kmh': speedKmh,
      'direction': dir,
      'has_iot_hardware': _hasIotHardware,
      if (_batteryLevel != null) 'battery_level': _batteryLevel,
      'is_charging': _isCharging,
    };

    final locationPayload = <String, dynamic>{
      'driver_id': widget.driverId,
      'is_active': isActive,
      'route_code': cleanRouteCode,
      'occupied_seats': occupiedSeats,
      'max_capacity': _maxCapacity,
      'last_updated': nowIso,
      'latitude': lat,
      'longitude': lng,
      'speed': speedMps,
      'speed_kmh': speedKmh,
      'direction': dir,
      'has_iot_hardware': _hasIotHardware,
      if (_batteryLevel != null) 'battery_level': _batteryLevel,
      'is_charging': _isCharging,
    };

    debugPrint(
      'GeoJeep sync -> driver=${widget.driverId} active=$isActive speed=$speedMps m/s ($speedKmh km/h) bat=$_batteryLevel charging=$_isCharging lat=$lat lng=$lng',
    );

    await Future.wait([
      _upsertActiveSessionRow(sessionPayload, isActive),
      _upsertDriverLocationRow(locationPayload, isActive),
    ]);

    _lastLocationSyncAt = nowUtc;
  }

  Future<void> _upsertActiveSessionRow(
    Map<String, dynamic> payload,
    bool isActive,
  ) async {
    try {
      await _supabase.from('active_driver_sessions').upsert(payload);
    } catch (e) {
      debugPrint('Error syncing active_driver_sessions: $e');
      if (mounted && isActive) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              'Session sync error: $e',
              style: const TextStyle(fontSize: 15.5),
            ),
          ),
        );
      }
    }
  }

  Future<void> _upsertDriverLocationRow(
    Map<String, dynamic> payload,
    bool isActive,
  ) async {
    try {
      await _supabase.from('driver_locations').upsert(payload);
    } catch (e) {
      debugPrint('Error syncing driver_locations: $e');
      if (mounted && isActive) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              'GPS broadcast error: $e',
              style: const TextStyle(fontSize: 15.5),
            ),
          ),
        );
      }
    }
  }

  Future<void> _syncSeatCountToSupabase(int count) async {
    await _upsertTelemetryTables(
      isActive: _isDriving,
      occupiedSeats: count,
    );
  }

  Future<void> _adjustOccupiedSeats(int newCount) async {
    if (_isUpdatingSeats) return;
    final clamped = newCount.clamp(0, _maxCapacity);
    setState(() {
      _isUpdatingSeats = true;
      _occupiedSeats = clamped;
    });

    try {
      await _writeSeatCountToEsp32(clamped);
      await _syncSeatCountToSupabase(clamped);
    } finally {
      if (mounted) setState(() => _isUpdatingSeats = false);
    }
  }

  // ============================================================
  // SINGLE ROUTE DESIGNATION & GPS BROADCASTING
  // ============================================================

  Future<void> _loadDriverDesignationAndSync(
      {bool isRealtimeRefresh = false}) async {
    try {
      Map<String, dynamic>? userData;
      try {
        userData = await _supabase
            .from('users')
            .select('''
              full_name,
              operator_id,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              has_iot_hardware,
              account_status
            ''')
            .eq('id', widget.driverId)
            .maybeSingle();
      } catch (_) {
        userData = await _supabase
            .from('users')
            .select('''
              full_name,
              operator_id,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              account_status
            ''')
            .eq('id', widget.driverId)
            .maybeSingle();
      }

      if (userData == null) {
        if (mounted) {
          setState(() {
            _assignmentError = 'Driver profile not found in users table.';
            _isLoading = false;
          });
        }
        return;
      }

      final accountStatus =
          userData['account_status']?.toString().toLowerCase() ?? 'approved';
      if (accountStatus == 'suspended' || accountStatus == 'inactive') {
        if (_isDriving) {
          await _forceStopDriving(
              'Your account is currently $accountStatus. Contact your operator.');
        }
        if (mounted) {
          setState(() {
            _assignmentError =
                'Account is $accountStatus. Please contact your operator.';
            _isLoading = false;
          });
        }
        return;
      }

      final String primaryCode = _sanitizeRouteCode(
          userData['designated_route_code']?.toString() ?? '');

      String primaryName = _formatFallbackRouteCode(primaryCode);
      try {
        final routeRow = await _supabase
            .from('routes')
            .select('route_code, route_name')
            .eq('route_code', primaryCode)
            .maybeSingle();
        if (routeRow != null &&
            (routeRow['route_name']?.toString().isNotEmpty ?? false)) {
          final fetchedName = routeRow['route_name'].toString();
          if (!_isExcludedRoute(primaryCode, fetchedName)) {
            primaryName = _formatBidirectionalName(fetchedName);
          }
        }
      } catch (e) {
        debugPrint('Route lookup fallback used: $e');
      }

      final capacity = (userData['max_capacity'] as num?)?.toInt() ?? 16;
      final operatorId = userData['operator_id']?.toString();
      final plate = userData['jeep_plate_number']?.toString();
      final bool hasHardware = userData['has_iot_hardware'] == true;

      if (!hasHardware && _isBleConnected) {
        await _disconnectEsp32Ble();
      }

      if (hasHardware && !_isBleConnected && _isDriving) {
        _positionStream?.cancel();
        _positionStream = null;
        await _updateDriverStatus(false, notifyOperator: true);
        if (mounted) setState(() => _isDriving = false);
      }

      if (mounted) {
        setState(() {
          _assignmentError = null;
          _driverName = userData!['full_name']?.toString();
          _assignedOperatorId = operatorId;
          _assignedPlateNumber = plate;
          _maxCapacity = capacity;
          _hasIotHardware = hasHardware;
          _assignedRouteCode = primaryCode;
          _assignedRouteName = primaryName;
        });

        if (_isDriving) {
          await _updateDriverStatus(true);
        }
        if (!mounted) return;

        if (isRealtimeRefresh) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: _cardSurface,
              content: Text(
                'Assigned Route: $primaryName (${hasHardware ? "ESP32 Sensor" : "GPS Only"})',
                style: const TextStyle(
                  color: _glowGold,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }
      }

      if (!isRealtimeRefresh) {
        try {
          final sessionData = await _supabase
              .from('active_driver_sessions')
              .select('duty_status, occupied_seats')
              .eq('driver_id', widget.driverId)
              .maybeSingle();

          if (sessionData != null && mounted) {
            final isOnDuty =
                sessionData['duty_status']?.toString().toLowerCase() ==
                    'on_duty';

            final bool canResumeDuty =
                isOnDuty && (!hasHardware || _isBleConnected);

            setState(() {
              _isDriving = canResumeDuty;
              _occupiedSeats =
                  (sessionData['occupied_seats'] as num?)?.toInt() ?? 0;
            });

            if (canResumeDuty) {
              final fix = await _acquireBestInitialPosition();
              if (fix != null) _lastPosition = fix;
              await _updateDriverStatus(true);
              await _startLocationStream();
            } else if (isOnDuty && !canResumeDuty) {
              await _updateDriverStatus(false, notifyOperator: true);
            }
          }
        } catch (e) {
          debugPrint('Session restore check skipped: $e');
        }
      }
    } catch (e) {
      debugPrint('Error loading driver designation: $e');
      if (mounted && !isRealtimeRefresh) {
        setState(() {
          _assignedRouteCode = 'alfonso_olivarez';
          _assignedRouteName = 'Alfonso ⇄ Olivarez';
          _assignmentError = null;
        });
      }
    } finally {
      if (mounted && !isRealtimeRefresh) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _listenToDriverProfileChanges() {
    _driverProfileChannel = _supabase
        .channel('users:driver_${widget.driverId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'users',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.driverId,
          ),
          callback: (payload) {
            if (!mounted) return;
            _loadDriverDesignationAndSync(isRealtimeRefresh: true);
          },
        )
        .subscribe();
  }

  Future<void> _forceStopDriving(String reason) async {
    _positionStream?.cancel();
    _positionStream = null;
    await _updateDriverStatus(false, notifyOperator: true);
    if (mounted) {
      setState(() => _isDriving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(
            reason,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
  }

  Future<bool> _handleLocationPermission() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location services are disabled. Please enable GPS.',
              style: TextStyle(fontSize: 15.5),
            ),
          ),
        );
      }
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location permissions are denied.',
                style: TextStyle(fontSize: 15.5),
              ),
            ),
          );
        }
        return false;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location permissions are permanently denied.',
              style: TextStyle(fontSize: 15.5),
            ),
          ),
        );
      }
      return false;
    }

    return true;
  }

  Future<Position?> _acquireBestInitialPosition() async {
    if (_lastPosition != null &&
        _isValidCoord(_lastPosition!.latitude, _lastPosition!.longitude)) {
      return _lastPosition;
    }

    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null &&
          _isValidCoord(lastKnown.latitude, lastKnown.longitude)) {
        return lastKnown;
      }
    } catch (_) {}

    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(milliseconds: 2500),
        ),
      );
      if (_isValidCoord(pos.latitude, pos.longitude)) {
        return pos;
      }
    } catch (_) {}

    final fallback =
        _routeOriginCoords[_sanitizeRouteCode(_assignedRouteCode)] ??
            (14.129731, 120.860884);
    return Position(
      latitude: fallback.$1,
      longitude: fallback.$2,
      timestamp: DateTime.now().toUtc(),
      accuracy: 25.0,
      altitude: 0.0,
      altitudeAccuracy: 0.0,
      heading: 0.0,
      headingAccuracy: 0.0,
      speed: 0.0,
      speedAccuracy: 0.0,
    );
  }

  Future<void> _startLocationStream() async {
    _positionStream?.cancel();

    late LocationSettings locationSettings;

    if (defaultTargetPlatform == TargetPlatform.android) {
      locationSettings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: const Duration(milliseconds: 1000),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationText:
              "GeoJeep is broadcasting your GPS location to commuters",
          notificationTitle: "You are currently ON DUTY",
          enableWakeLock: true,
        ),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      locationSettings = AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
      );
    } else {
      locationSettings = const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
      );
    }

    _positionStream = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen((Position position) {
      if (!_isValidCoord(position.latitude, position.longitude)) return;

      _lastPosition = position;
      final now = DateTime.now().toUtc();
      if (_lastLocationSyncAt != null &&
          now.difference(_lastLocationSyncAt!) < _gpsUpsertMinInterval) {
        return;
      }
      _updateLocationInDatabase(position);
    });
  }

  Future<bool> _confirmStopDutyDialog() async {
    HapticFeedback.mediumImpact();
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: const Color(0xFFDC2626).withValues(alpha: 0.7),
            width: 1.5,
          ),
        ),
        title: const Row(
          children: [
            Icon(
              Icons.stop_circle_rounded,
              color: Color(0xFFF87171),
              size: 28,
            ),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'End Duty & Go Offline?',
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          'Stopping duty will immediately hide your jeepney from the commuter map and pause live GPS tracking.\n\nAre you sure you want to go OFF DUTY?',
          style: TextStyle(
            color: _textSecondary,
            fontSize: 15.5,
            height: 1.45,
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: const BorderSide(color: Colors.white30, width: 1.3),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text(
                    'Stay On Duty',
                    style: TextStyle(
                      color: _textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text(
                    'Yes, Stop Duty',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _toggleDriving() async {
    if (_isStartingDuty) return;

    if (_isDriving) {
      final confirmed = await _confirmStopDutyDialog();
      if (!confirmed) return;

      _positionStream?.cancel();
      _positionStream = null;
      await _updateDriverStatus(false, notifyOperator: true);
      if (mounted) {
        setState(() => _isDriving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _cardSurface,
            duration: const Duration(seconds: 2),
            content: const Text(
              'You are now OFF DUTY. Live GPS broadcast stopped.',
              style: TextStyle(
                color: _textSecondary,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }
      return;
    }

    if (_requiresEsp32Connection) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text(
              'Please connect to GeoJeep-ESP32 via BLE before starting duty.',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
      return;
    }

    setState(() => _isStartingDuty = true);
    try {
      final hasPermission = await _handleLocationPermission();
      if (!hasPermission) return;

      await _refreshBatteryStatus(syncToBackend: false);

      final initialFix = await _acquireBestInitialPosition();
      if (initialFix != null) {
        _lastPosition = initialFix;
      }

      if (!mounted) return;
      setState(() => _isDriving = true);

      await _upsertTelemetryTables(
        isActive: true,
        occupiedSeats: _occupiedSeats,
        position: initialFix,
      );
      await _startLocationStream();
    } finally {
      if (mounted) setState(() => _isStartingDuty = false);
    }
  }

  Future<void> _updateLocationInDatabase(Position position) async {
    await _upsertTelemetryTables(
      isActive: true,
      occupiedSeats: _occupiedSeats,
      position: position,
    );
  }

  Future<void> _updateDriverStatus(
    bool isActive, {
    bool notifyOperator = false,
  }) async {
    await _upsertTelemetryTables(
      isActive: isActive,
      occupiedSeats: _occupiedSeats,
    );
    if (!isActive && notifyOperator) {
      await _notifyOperatorOffDuty();
    }
  }

  // ============================================================
  // PHONE BATTERY BADGE & LOW BATTERY BANNER
  // ============================================================

  Widget _buildPhoneBatteryBadge() {
    final int? level = _batteryLevel;
    final Color statusColor;
    final IconData statusIcon;

    if (level == null) {
      statusColor = _textSecondary;
      statusIcon = Icons.battery_unknown_rounded;
    } else if (_isCharging) {
      statusColor = Colors.lightBlueAccent;
      statusIcon = Icons.battery_charging_full_rounded;
    } else if (level <= 10) {
      statusColor = const Color(0xFFF87171);
      statusIcon = Icons.battery_alert_rounded;
    } else if (level <= 20) {
      statusColor = _glowGold;
      statusIcon = Icons.battery_2_bar_rounded;
    } else if (level <= 50) {
      statusColor = Colors.greenAccent;
      statusIcon = Icons.battery_4_bar_rounded;
    } else {
      statusColor = Colors.greenAccent;
      statusIcon = Icons.battery_full_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.7),
          width: 1.3,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(statusIcon, size: 18, color: statusColor),
          const SizedBox(width: 4),
          Text(
            level != null ? '$level%' : '--%',
            style: TextStyle(
              color: statusColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLowBatteryWarningBanner() {
    final level = _batteryLevel ?? 0;
    final bool isCritical = level <= 10;
    final Color bannerColor =
        isCritical ? const Color(0xFFDC2626) : const Color(0xFFD97706);

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: bannerColor.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: bannerColor, width: 1.6),
      ),
      child: Row(
        children: [
          Icon(
            isCritical
                ? Icons.battery_alert_rounded
                : Icons.battery_2_bar_rounded,
            color: isCritical ? const Color(0xFFFCA5A5) : _glowGold,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isCritical
                      ? 'CRITICAL PHONE BATTERY ($level%)'
                      : 'LOW PHONE BATTERY ($level%)',
                  style: TextStyle(
                    color: isCritical ? const Color(0xFFFCA5A5) : _glowGold,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Connect your phone charger now so live GPS & operator monitoring stay active.',
                  style: TextStyle(
                    color: _textPrimary,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // HYBRID OCCUPANCY CARDS (ESP32 BLE vs PHONE-ONLY QUICK STATUS)
  // ============================================================

  Widget _buildEsp32OccupancyCard(int availableSeats) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: _isBleConnected
              ? Colors.lightBlueAccent.withValues(alpha: 0.75)
              : _accentAmber.withValues(alpha: 0.75),
          width: 1.6,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.sensors_rounded, color: _glowGold, size: 20),
                  SizedBox(width: 7),
                  Text(
                    'ESP32 ToF OCCUPANCY',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: _glowGold,
                    ),
                  ),
                ],
              ),
              GestureDetector(
                onTap: _connectToEsp32Ble,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    color: _isBleConnected
                        ? Colors.lightBlueAccent.withValues(alpha: 0.2)
                        : _accentAmber.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _isBleConnected
                          ? Colors.lightBlueAccent
                          : _glowGold,
                      width: 1.4,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isBleScanning)
                        const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: _glowGold,
                          ),
                        )
                      else
                        Icon(
                          _isBleConnected
                              ? Icons.bluetooth_connected_rounded
                              : Icons.bluetooth_searching_rounded,
                          size: 18,
                          color: _isBleConnected
                              ? Colors.lightBlueAccent
                              : _glowGold,
                        ),
                      const SizedBox(width: 6),
                      Text(
                        _isBleScanning
                            ? 'SCANNING...'
                            : (_isBleConnected
                                ? 'BLE CONNECTED'
                                : 'CONNECT BLE'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: _isBleConnected
                              ? Colors.lightBlueAccent
                              : _glowGold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (!_isBleConnected) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _accentAmber.withValues(alpha: 0.55)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.bluetooth_disabled_rounded,
                      color: _glowGold, size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'ESP32 connection required before starting duty.',
                      style: TextStyle(
                        color: _textSecondary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                padding: const EdgeInsets.all(14),
                style: IconButton.styleFrom(
                  backgroundColor: _inputSurface,
                  side: BorderSide(
                    color: _accentAmber.withValues(alpha: 0.55),
                    width: 1.4,
                  ),
                ),
                icon: const Icon(Icons.remove_rounded,
                    color: _textPrimary, size: 30),
                onPressed: _occupiedSeats > 0
                    ? () => _adjustOccupiedSeats(_occupiedSeats - 1)
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  '$_occupiedSeats / $_maxCapacity',
                  style: const TextStyle(
                    fontSize: 52,
                    fontWeight: FontWeight.w800,
                    color: _textPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                padding: const EdgeInsets.all(14),
                style: IconButton.styleFrom(
                  backgroundColor: _inputSurface,
                  side: BorderSide(
                    color: _accentAmber.withValues(alpha: 0.55),
                    width: 1.4,
                  ),
                ),
                icon:
                    const Icon(Icons.add_rounded, color: _textPrimary, size: 30),
                onPressed: _occupiedSeats < _maxCapacity
                    ? () => _adjustOccupiedSeats(_occupiedSeats + 1)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                decoration: BoxDecoration(
                  color: availableSeats > 0
                      ? Colors.green.withValues(alpha: 0.2)
                      : Colors.red.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: availableSeats > 0
                        ? Colors.greenAccent
                        : Colors.redAccent,
                    width: 1.4,
                  ),
                ),
                child: Text(
                  availableSeats > 0
                      ? '$availableSeats Available Seats'
                      : 'FULL CAPACITY',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: availableSeats > 0
                        ? Colors.greenAccent
                        : Colors.redAccent,
                  ),
                ),
              ),
              if (_occupiedSeats > 0) ...[
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => _adjustOccupiedSeats(0),
                  child: const Text(
                    'Reset',
                    style: TextStyle(
                      color: _textSecondary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickLoadStatusCard() {
    final halfSeats = (_maxCapacity * 0.5).round();
    final bool isFull = _occupiedSeats >= _maxCapacity;
    final bool isHalf = !isFull && _occupiedSeats >= halfSeats;
    final bool isAvailable = !isFull && !isHalf;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(22),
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
              const Text(
                'PASSENGER LOAD STATUS',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: _glowGold,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: _inputSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white30),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.smartphone_rounded,
                        size: 16, color: _textPrimary),
                    SizedBox(width: 5),
                    Text(
                      'GPS ONLY UNIT',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: _textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Tap a quick status below so commuters know if seats are open:',
            style: TextStyle(fontSize: 15, color: _textSecondary),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _loadPresetButton(
                  label: 'Available',
                  icon: Icons.event_seat_rounded,
                  targetSeats: 0,
                  color: Colors.greenAccent,
                  isSelected: isAvailable,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _loadPresetButton(
                  label: 'Half Full',
                  icon: Icons.groups_rounded,
                  targetSeats: halfSeats,
                  color: _glowGold,
                  isSelected: isHalf,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _loadPresetButton(
                  label: 'Full',
                  icon: Icons.block_rounded,
                  targetSeats: _maxCapacity,
                  color: Colors.redAccent,
                  isSelected: isFull,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _loadPresetButton({
    required String label,
    required IconData icon,
    required int targetSeats,
    required Color color,
    required bool isSelected,
  }) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor:
            isSelected ? color.withValues(alpha: 0.2) : _inputSurface,
        side: BorderSide(
          color: isSelected ? color : Colors.white24,
          width: isSelected ? 1.8 : 1.1,
        ),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      onPressed: () {
        HapticFeedback.selectionClick();
        _adjustOccupiedSeats(targetSeats);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 26, color: isSelected ? color : _textSecondary),
          const SizedBox(height: 7),
          Text(
            label,
            style: TextStyle(
              color: isSelected ? color : _textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final availableSeats = (_maxCapacity - _occupiedSeats).clamp(0, _maxCapacity);
    final bool hasValidAssignment = _assignmentError == null;
    final bool canToggleDuty = hasValidAssignment &&
        !_isStartingDuty &&
        (_isDriving || !_requiresEsp32Connection);

    return DoubleBackToExit(
      child: Scaffold(
        backgroundColor: _bgObsidian,
        appBar: AppBar(
          leading: const Padding(
            padding: EdgeInsets.only(left: 14),
            child: Icon(
              Icons.directions_bus_filled_rounded,
              color: _glowGold,
              size: 28,
            ),
          ),
          leadingWidth: 46,
          title: const Text(
            'Jeepney Driver Console',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
          backgroundColor: _cardSurface,
          elevation: 0,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1.2),
            child: Container(
              height: 1.2,
              color: _accentAmber.withValues(alpha: 0.45),
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded,
                  color: _glowGold, size: 28),
              tooltip: 'Sync Assignment',
              onPressed: () async {
                await _refreshBatteryStatus(syncToBackend: false);
                if (!mounted) return;
                await _loadDriverDesignationAndSync(isRealtimeRefresh: true);
              },
            ),
            IconButton(
              icon: const Icon(Icons.logout_rounded,
                  color: _textSecondary, size: 28),
              tooltip: 'Logout',
              onPressed: () => LogoutHelper.confirmAndLogout(
                context,
                customWarning: _isDriving
                    ? 'You are currently ON DUTY broadcasting live GPS. Logging out will end your trip and take you offline. Continue?'
                    : null,
                onBeforeSignOut: () async {
                  await _disconnectEsp32Ble();
                  if (_isDriving) {
                    await _updateDriverStatus(false, notifyOperator: true);
                    _positionStream?.cancel();
                  }
                },
              ),
            )
          ],
        ),

        bottomNavigationBar: _isLoading
            ? null
            : SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  decoration: BoxDecoration(
                    color: _cardSurface,
                    border: Border(
                      top: BorderSide(
                        color: _accentAmber.withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                    ),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 62,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: !canToggleDuty
                            ? Colors.white24
                            : (_isDriving
                                ? const Color(0xFFDC2626)
                                : _accentAmber),
                        disabledBackgroundColor: Colors.white12,
                        disabledForegroundColor: Colors.white38,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                        elevation: canToggleDuty ? 4 : 0,
                      ),
                      onPressed: canToggleDuty ? _toggleDriving : null,
                      icon: _isStartingDuty
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.6,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _isDriving
                                  ? Icons.stop_circle_rounded
                                  : (_requiresEsp32Connection
                                      ? Icons.bluetooth_disabled_rounded
                                      : Icons.play_arrow_rounded),
                              size: 32,
                            ),
                      label: Text(
                        _isStartingDuty
                            ? 'ACQUIRING GPS FIX...'
                            : (_isDriving
                                ? 'STOP DUTY'
                                : (_requiresEsp32Connection
                                    ? 'CONNECT ESP32 TO START'
                                    : 'START DUTY')),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                    color: _accentAmber, strokeWidth: 3.5))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isLowBattery) _buildLowBatteryWarningBanner(),

                    Container(
                      padding: const EdgeInsets.symmetric(
                          vertical: 22, horizontal: 20),
                      decoration: BoxDecoration(
                        color: _cardSurface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: _isDriving
                              ? Colors.greenAccent.withValues(alpha: 0.75)
                              : _accentAmber.withValues(alpha: 0.6),
                          width: 1.6,
                        ),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  _driverName ?? 'Jeepney Unit',
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    color: _textPrimary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _buildPhoneBatteryBadge(),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 13, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _isDriving
                                      ? Colors.green.withValues(alpha: 0.22)
                                      : Colors.white10,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: _isDriving
                                        ? Colors.greenAccent
                                        : Colors.white30,
                                    width: 1.3,
                                  ),
                                ),
                                child: Text(
                                  _isDriving ? 'ON DUTY' : 'OFF DUTY',
                                  style: TextStyle(
                                    color: _isDriving
                                        ? Colors.greenAccent
                                        : _textSecondary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _inputSurface,
                              border: Border.all(
                                color: _isDriving
                                    ? Colors.greenAccent
                                    : _accentAmber.withValues(alpha: 0.65),
                                width: 1.8,
                              ),
                            ),
                            child: Icon(
                              _isDriving
                                  ? Icons.gps_fixed_rounded
                                  : Icons.gps_off_rounded,
                              size: 52,
                              color:
                                  _isDriving ? Colors.greenAccent : _glowGold,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _isDriving
                                ? 'BROADCASTING LOCATION'
                                : 'CURRENTLY OFFLINE',
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              color: _textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isDriving
                                ? 'Commuters can see your live position and seat availability.'
                                : (_requiresEsp32Connection
                                    ? 'Tap CONNECT BLE below to pair your ESP32 sensor before starting duty.'
                                    : 'Tap START DUTY below to begin broadcasting your trip.'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15.5,
                              color: _textSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    if (_hasIotHardware)
                      _buildEsp32OccupancyCard(availableSeats)
                    else
                      _buildQuickLoadStatusCard(),
                    const SizedBox(height: 22),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Assigned Unit Route:',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: _textPrimary,
                          ),
                        ),
                        if (_assignedPlateNumber != null &&
                            _assignedPlateNumber!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 13, vertical: 6),
                            decoration: BoxDecoration(
                              color: _accentAmber.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _accentAmber.withValues(alpha: 0.65),
                                width: 1.3,
                              ),
                            ),
                            child: Text(
                              'Plate: $_assignedPlateNumber',
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: _glowGold,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    if (!hasValidAssignment)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.14),
                          border: Border.all(color: _accentAmber, width: 1.4),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: _glowGold, size: 26),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _assignmentError!,
                                style: const TextStyle(
                                  color: _textPrimary,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: _cardSurface,
                          border: Border.all(
                            color: _accentAmber.withValues(alpha: 0.65),
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.lock_rounded,
                                    color: _glowGold, size: 24),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _assignedRouteName,
                                    style: const TextStyle(
                                      fontSize: 18.5,
                                      fontWeight: FontWeight.w800,
                                      color: _textPrimary,
                                    ),
                                  ),
                                ),
                                const Icon(Icons.verified_rounded,
                                    color: Colors.greenAccent, size: 24),
                              ],
                            ),
                            Divider(
                              height: 26,
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _isReturnTrip
                                            ? 'CURRENT BOUND (VICE VERSA)'
                                            : 'CURRENT BOUND (OUTBOUND)',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.8,
                                          color: _textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _getActiveDirectionLabel(),
                                        style: const TextStyle(
                                          fontSize: 17.5,
                                          fontWeight: FontWeight.w800,
                                          color: _glowGold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _inputSurface,
                                    foregroundColor: _glowGold,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 15, vertical: 12),
                                    side: BorderSide(
                                      color: _accentAmber.withValues(alpha: 0.7),
                                      width: 1.4,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: _toggleCorridorDirection,
                                  icon: const Icon(Icons.swap_horiz_rounded,
                                      size: 22),
                                  label: const Text(
                                    'Switch Bound',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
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
              ),
      ),
    );
  }
}