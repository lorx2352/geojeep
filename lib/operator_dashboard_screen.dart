import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'operator_invite_screen.dart';
import 'login_screen.dart';

typedef DriverRecord = Map<String, dynamic>;
typedef RouteLookup = Map<String, String>;

class OperatorDashboardScreen extends StatefulWidget {
  const OperatorDashboardScreen({super.key});

  @override
  State<OperatorDashboardScreen> createState() =>
      _OperatorDashboardScreenState();
}

class _OperatorDashboardScreenState extends State<OperatorDashboardScreen> {
  final _supabase = Supabase.instance.client;

  // GeoJeep High-Contrast Dark Obsidian & Amber Palette (Matches CommuterScreen)
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _inputSurface = Color(0xFF222834);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);

  // Tagaytay / Cavite Corridor Default Center
  static const LatLng _defaultMapCenter = LatLng(14.1153, 120.9621);

  static const RouteLookup _defaultRoutes = {
    'alfonso_olivarez': 'Alfonso ⇄ Olivarez',
    'indang_olivarez': 'Indang ⇄ Olivarez',
  };

  // Exact Franchise Polylines for Fleet Route Deviation Check
  static const Map<String, List<LatLng>> _franchisePolylines = {
    'alfonso_olivarez': [
      LatLng(14.129731, 120.860884),
      LatLng(14.120862, 120.863345),
      LatLng(14.110193, 120.872806),
      LatLng(14.099742, 120.881571),
      LatLng(14.088270, 120.881388),
      LatLng(14.085834, 120.887959),
      LatLng(14.088241, 120.895139),
      LatLng(14.089149, 120.902839),
      LatLng(14.088064, 120.907432),
      LatLng(14.090990, 120.911551),
      LatLng(14.096578, 120.917017),
      LatLng(14.102352, 120.949430),
      LatLng(14.103275, 120.932515),
      LatLng(14.102758, 120.940684),
      LatLng(14.095324, 120.940190),
      LatLng(14.099228, 120.943913),
      LatLng(14.102523, 120.950473),
      LatLng(14.108022, 120.955598),
      LatLng(14.115147, 120.962007),
      LatLng(14.122578, 120.959232),
    ],
    'indang_olivarez': [
      LatLng(14.197066, 120.877679),
      LatLng(14.196557, 120.875766),
      LatLng(14.194001, 120.878318),
      LatLng(14.185553, 120.883254),
      LatLng(14.181122, 120.889284),
      LatLng(14.171024, 120.895365),
      LatLng(14.156539, 120.903099),
      LatLng(14.145265, 120.904213),
      LatLng(14.132325, 120.903275),
      LatLng(14.121906, 120.908589),
      LatLng(14.111075, 120.910867),
      LatLng(14.098978, 120.918126),
      LatLng(14.102352, 120.949430),
      LatLng(14.108022, 120.955598),
      LatLng(14.122559, 120.959133),
    ],
  };

  bool _isLoading = false;
  bool _isFleetMapReady = false;
  int _selectedTabIndex = 0; // 0 = Fleet Roster, 1 = Live Map, 2 = Driver Reports

  List<DriverRecord> _fleetDrivers = [];
  List<DriverRecord> _pendingInvites = [];
  List<DriverRecord> _driverReports = [];
  List<DriverRecord> _offDutyNotifications = [];
  RouteLookup _routesMap = Map<String, String>.from(_defaultRoutes);

  final Map<String, Map<String, dynamic>> _driverTelemetryMap = {};
  final MapController _fleetMapController = MapController();
  String? _focusedDriverId;

  String _searchQuery = '';
  String _statusFilter = 'ALL'; // ALL, ON_DUTY, OFF_DUTY
  String _reportStatusFilter = 'ALL'; // ALL, OPEN, RESOLVED
  final TextEditingController _searchCtrl = TextEditingController();

  StreamSubscription<List<DriverRecord>>? _sessionsStream;
  StreamSubscription<List<DriverRecord>>? _locationsStream;
  StreamSubscription<List<DriverRecord>>? _reportsStream;
  RealtimeChannel? _offDutyNotifChannel;
  final Set<String> _seenOffDutyEventKeys = {};

  List<DriverRecord> get _unreadOffDutyAlerts => _offDutyNotifications
      .where((row) => row['is_read'] != true)
      .toList();

  @override
  void initState() {
    super.initState();
    _fetchFleetData();
    _fetchOffDutyNotifications();
    _subscribeToLiveSessions();
    _subscribeToLiveLocations();
    _subscribeToDriverReports();
    _subscribeToOffDutyNotifications();
  }

  @override
  void dispose() {
    _sessionsStream?.cancel();
    _locationsStream?.cancel();
    _reportsStream?.cancel();
    if (_offDutyNotifChannel != null) {
      _supabase.removeChannel(_offDutyNotifChannel!);
    }
    _searchCtrl.dispose();
    _fleetMapController.dispose();
    super.dispose();
  }

  double _parseSpeedKmh(Map<String, dynamic>? row) {
    if (row == null) return 0.0;
    final num? explicitKmh = row['speed_kmh'] as num?;
    if (explicitKmh != null && explicitKmh.isFinite && explicitKmh > 0) {
      return explicitKmh.toDouble().clamp(0.0, 150.0);
    }

    final num? speedMps = row['speed'] as num?;
    if (speedMps != null && speedMps.isFinite && speedMps > 0.2) {
      return (speedMps.toDouble() * 3.6).clamp(0.0, 150.0);
    }

    return 0.0;
  }

  double? _parseCoord(dynamic val) {
    if (val is num && val.isFinite) return val.toDouble();
    if (val is String) return double.tryParse(val);
    return null;
  }

  void _safeMoveFleetMap(LatLng target, double zoom) {
    if (!_isFleetMapReady) return;
    try {
      _fleetMapController.move(target, zoom);
    } catch (e) {
      debugPrint('Safe fleet map move skipped: $e');
    }
  }

  (double?, double?) _resolveOffDutyCoordinates(DriverRecord alert) {
    final directLat = _parseCoord(alert['latitude']);
    final directLng = _parseCoord(alert['longitude']);
    if (directLat != null &&
        directLng != null &&
        (directLat != 0.0 || directLng != 0.0)) {
      return (directLat, directLng);
    }

    final dId = alert['driver_id']?.toString() ?? '';
    final telemetry = _driverTelemetryMap[dId];
    final telLat = _parseCoord(telemetry?['latitude']);
    final telLng = _parseCoord(telemetry?['longitude']);
    if (telLat != null &&
        telLng != null &&
        (telLat != 0.0 || telLng != 0.0)) {
      return (telLat, telLng);
    }

    final matchedDriver = _fleetDrivers.cast<DriverRecord?>().firstWhere(
          (d) => d?['id']?.toString() == dId,
          orElse: () => null,
        );
    final drvLat = _parseCoord(matchedDriver?['latitude']);
    final drvLng = _parseCoord(matchedDriver?['longitude']);
    if (drvLat != null &&
        drvLng != null &&
        (drvLat != 0.0 || drvLng != 0.0)) {
      return (drvLat, drvLng);
    }

    return (null, null);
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

  bool _isReportResolved(DriverRecord report) {
    final status =
        (report['status']?.toString() ?? 'open').trim().toLowerCase();
    return status == 'resolved' ||
        status == 'closed' ||
        status == 'acknowledged';
  }

  String _formatOffDutyAlertText(DriverRecord row) {
    final message = row['message']?.toString().trim();
    if (message != null && message.isNotEmpty) return message;
    final driverName = row['driver_name']?.toString().trim() ?? 'A driver';
    final plate = row['jeep_plate_number']?.toString().trim();
    return '$driverName${plate != null && plate.isNotEmpty ? ' ($plate)' : ''} went OFF DUTY.';
  }

  Future<void> _fetchOffDutyNotifications() async {
    final operatorId = _supabase.auth.currentUser?.id;
    if (operatorId == null) return;

    try {
      final rows = await _supabase
          .from('operator_notifications')
          .select('*')
          .eq('operator_id', operatorId)
          .eq('event_type', 'driver_off_duty')
          .order('created_at', ascending: false)
          .limit(50);

      if (!mounted) return;
      final list = List<DriverRecord>.from(rows);
      for (final item in list) {
        final key = item['id']?.toString() ??
            '${item['driver_id']}_${item['created_at']}';
        _seenOffDutyEventKeys.add(key);
      }
      setState(() {
        _offDutyNotifications = list;
      });
    } catch (e) {
      debugPrint('Error fetching off-duty notifications: $e');
    }
  }

  Future<void> _markOffDutyAlertAsRead(DriverRecord alert) async {
    if (alert['is_read'] == true) return;
    final alertId = alert['id'];

    if (mounted) {
      setState(() {
        _offDutyNotifications = _offDutyNotifications.map((item) {
          final sameItem = alertId != null
              ? item['id'] == alertId
              : identical(item, alert);
          return sameItem
              ? <String, dynamic>{...item, 'is_read': true}
              : item;
        }).toList();
      });
    }

    if (alertId == null) return;
    try {
      await _supabase
          .from('operator_notifications')
          .update({'is_read': true}).eq('id', alertId);
    } catch (e) {
      debugPrint('Error marking off-duty alert as read: $e');
    }
  }

  Future<void> _markAllOffDutyAlertsAsRead() async {
    final operatorId = _supabase.auth.currentUser?.id;
    if (operatorId == null || _unreadOffDutyAlerts.isEmpty) return;

    if (mounted) {
      setState(() {
        _offDutyNotifications = _offDutyNotifications
            .map((item) => <String, dynamic>{...item, 'is_read': true})
            .toList();
      });
    }

    try {
      await _supabase
          .from('operator_notifications')
          .update({'is_read': true})
          .eq('operator_id', operatorId)
          .eq('event_type', 'driver_off_duty')
          .eq('is_read', false);
    } catch (e) {
      debugPrint('Error marking all off-duty alerts as read: $e');
    }
  }

  void _openOffDutyMapDialog(DriverRecord alert) {
    _markOffDutyAlertAsRead(alert);

    final (lat, lng) = _resolveOffDutyCoordinates(alert);
    final hasCoords = lat != null && lng != null;
    final LatLng targetPoint =
        hasCoords ? LatLng(lat, lng) : _defaultMapCenter;
    final String titleText = _formatOffDutyAlertText(alert);
    final String timeLabel = _formatRelativeTime(alert['created_at']);
    final String routeCode = _normalizeRouteCode(
      alert['route_code']?.toString() ?? '',
    );
    final String routeLabel = routeCode.isNotEmpty
        ? (_routesMap[routeCode] ?? _formatFallbackRouteCode(routeCode))
        : '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: _accentAmber, width: 1.5),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.location_on_rounded,
                        color: _glowGold, size: 26),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Off-Duty Location Map',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded,
                          color: _textSecondary, size: 24),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                Text(
                  titleText,
                  style: const TextStyle(
                    color: _glowGold,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  routeLabel.isNotEmpty
                      ? '$routeLabel  •  $timeLabel'
                      : timeLabel,
                  style: const TextStyle(
                    color: _textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  height: 310,
                  decoration: BoxDecoration(
                    color: _inputSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: _accentAmber.withValues(alpha: 0.7),
                      width: 1.4,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      FlutterMap(
                        options: MapOptions(
                          initialCenter: targetPoint,
                          initialZoom: hasCoords ? 16.0 : 13.0,
                        ),
                        children: [
                          TileLayer(
                            urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.geojeeps.tracker',
                          ),
                          if (hasCoords)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: targetPoint,
                                  width: 130,
                                  height: 74,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: _bgObsidian
                                              .withValues(alpha: 0.92),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border: Border.all(
                                              color: _glowGold, width: 1.4),
                                        ),
                                        child: Text(
                                          alert['jeep_plate_number']
                                                  ?.toString() ??
                                              'OFF DUTY',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _glowGold,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Container(
                                        padding: const EdgeInsets.all(7),
                                        decoration: BoxDecoration(
                                          color: Colors.redAccent,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: Colors.white, width: 2),
                                        ),
                                        child: const Icon(
                                          Icons.directions_bus_filled_rounded,
                                          size: 18,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                      if (!hasCoords)
                        Positioned(
                          top: 12,
                          left: 12,
                          right: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: _bgObsidian.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _glowGold),
                            ),
                            child: const Text(
                              'No GPS coordinates recorded for this off-duty event. Showing corridor center.',
                              style: TextStyle(
                                color: _textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  hasCoords
                      ? 'Off-Duty Coordinates: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}'
                      : 'Off-Duty Coordinates: Unavailable',
                  style: const TextStyle(
                    color: _textSecondary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openOffDutyNotificationsSheet() {
    bool showOnlyUnread = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: _accentAmber, width: 1.5),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final displayed = showOnlyUnread
                ? _offDutyNotifications
                    .where((row) => row['is_read'] != true)
                    .toList()
                : _offDutyNotifications;

            return SafeArea(
              child: DraggableScrollableSheet(
                initialChildSize: 0.72,
                minChildSize: 0.45,
                maxChildSize: 0.92,
                expand: false,
                builder: (_, scrollController) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.notifications_active_rounded,
                                color: _glowGold, size: 26),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Off-Duty Notifications',
                                style: TextStyle(
                                  color: _textPrimary,
                                  fontSize: 19.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (_unreadOffDutyAlerts.isNotEmpty)
                              TextButton(
                                onPressed: () async {
                                  await _markAllOffDutyAlertsAsRead();
                                  setSheetState(() {});
                                },
                                child: const Text(
                                  'Mark All Read',
                                  style: TextStyle(
                                    color: _glowGold,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded,
                                  color: _textSecondary, size: 24),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ChoiceChip(
                              label: Text(
                                'All (${_offDutyNotifications.length})',
                                style: TextStyle(
                                  color: !showOnlyUnread
                                      ? Colors.white
                                      : _textSecondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              selected: !showOnlyUnread,
                              selectedColor: _accentAmber,
                              backgroundColor: _inputSurface,
                              onSelected: (_) =>
                                  setSheetState(() => showOnlyUnread = false),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(
                                'Unread (${_unreadOffDutyAlerts.length})',
                                style: TextStyle(
                                  color: showOnlyUnread
                                      ? Colors.white
                                      : _textSecondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              selected: showOnlyUnread,
                              selectedColor: _accentAmber,
                              backgroundColor: _inputSurface,
                              onSelected: (_) =>
                                  setSheetState(() => showOnlyUnread = true),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: displayed.isEmpty
                              ? Center(
                                  child: Text(
                                    showOnlyUnread
                                        ? 'No unread off-duty alerts.'
                                        : 'No off-duty notifications yet.',
                                    style: const TextStyle(
                                      color: _textSecondary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  controller: scrollController,
                                  itemCount: displayed.length,
                                  itemBuilder: (_, index) {
                                    final alert = displayed[index];
                                    final bool isUnread =
                                        alert['is_read'] != true;
                                    final text = _formatOffDutyAlertText(alert);
                                    final timeStr =
                                        _formatRelativeTime(alert['created_at']);
                                    final (lat, lng) =
                                        _resolveOffDutyCoordinates(alert);
                                    final hasCoords =
                                        lat != null && lng != null;

                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 10),
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: _inputSurface,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: isUnread
                                              ? _glowGold
                                              : Colors.white
                                                  .withValues(alpha: 0.14),
                                          width: isUnread ? 1.5 : 1.1,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Icon(
                                                Icons.logout_rounded,
                                                color: isUnread
                                                    ? _glowGold
                                                    : _textSecondary,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  text,
                                                  style: const TextStyle(
                                                    color: _textPrimary,
                                                    fontSize: 14.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              if (isUnread)
                                                Container(
                                                  margin: const EdgeInsets.only(
                                                      left: 6),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: _accentAmber,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                  ),
                                                  child: const Text(
                                                    'NEW',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            hasCoords
                                                ? '$timeStr  •  ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}'
                                                : '$timeStr  •  GPS not recorded',
                                            style: const TextStyle(
                                              color: _textSecondary,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.end,
                                            children: [
                                              if (isUnread)
                                                TextButton(
                                                  onPressed: () async {
                                                    await _markOffDutyAlertAsRead(
                                                        alert);
                                                    setSheetState(() {});
                                                  },
                                                  child: const Text(
                                                    'Mark Read',
                                                    style: TextStyle(
                                                      color: Colors.greenAccent,
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              const SizedBox(width: 6),
                                              ElevatedButton.icon(
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: _accentAmber,
                                                  foregroundColor: Colors.white,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                          horizontal: 12,
                                                          vertical: 8),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            12),
                                                  ),
                                                ),
                                                icon: const Icon(
                                                    Icons.map_rounded,
                                                    size: 17),
                                                label: const Text(
                                                  'Check Map',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                onPressed: () {
                                                  Navigator.pop(ctx);
                                                  _openOffDutyMapDialog(alert);
                                                },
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
                },
              ),
            );
          },
        );
      },
    );
  }

  void _subscribeToOffDutyNotifications() {
    if (_offDutyNotifChannel != null) {
      _supabase.removeChannel(_offDutyNotifChannel!);
      _offDutyNotifChannel = null;
    }

    final operatorId = _supabase.auth.currentUser?.id;
    if (operatorId == null) return;

    _offDutyNotifChannel = _supabase
        .channel('operator_off_duty_alerts:$operatorId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'operator_notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'operator_id',
            value: operatorId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final record = DriverRecord.from(payload.newRecord);
            final eventType =
                record['event_type']?.toString().toLowerCase() ?? '';
            if (eventType != 'driver_off_duty') return;

            final dedupKey = record['id']?.toString() ??
                '${record['driver_id']}_${record['created_at']}';
            if (!_seenOffDutyEventKeys.add(dedupKey)) return;

            final alertText = _formatOffDutyAlertText(record);

            setState(() {
              _offDutyNotifications.insert(0, record);
            });

            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: _cardSurface,
                duration: const Duration(seconds: 6),
                action: SnackBarAction(
                  label: 'Check Map',
                  textColor: _glowGold,
                  onPressed: () => _openOffDutyMapDialog(record),
                ),
                content: Row(
                  children: [
                    const Icon(Icons.notifications_active_rounded,
                        color: _glowGold, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        alertText,
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        )
        .subscribe();
  }

  void _subscribeToLiveSessions() {
    _sessionsStream?.cancel();
    _sessionsStream = _supabase
        .from('active_driver_sessions')
        .stream(primaryKey: ['driver_id']).listen((sessions) {
      if (!mounted || _fleetDrivers.isEmpty) return;

      final Map<String, Map<String, dynamic>> sessionMap = {
        for (final s in sessions) s['driver_id'].toString(): s
      };

      setState(() {
        _fleetDrivers = _fleetDrivers.map((driver) {
          final dId = driver['id'].toString();
          final liveSession = sessionMap[dId];
          final telemetry = _driverTelemetryMap[dId];
          final bool isOnDuty =
              liveSession?['duty_status']?.toString().toLowerCase() ==
                  'on_duty';
          final int occupied =
              (liveSession?['occupied_seats'] as num?)?.toInt() ?? 0;
          final int capacity = (driver['max_capacity'] as num?)?.toInt() ??
              (liveSession?['max_capacity'] as num?)?.toInt() ??
              16;
          final bool hasHardware = driver['has_iot_hardware'] == true ||
              liveSession?['has_iot_hardware'] == true;

          return <String, dynamic>{
            ...driver,
            'is_active': isOnDuty,
            'direction': liveSession?['direction']?.toString() ?? 'outbound',
            'occupied_seats': occupied,
            'max_capacity': capacity,
            'has_iot_hardware': hasHardware,
            'speed_kmh': isOnDuty ? (telemetry?['speed_kmh'] ?? 0.0) : 0.0,
            'latitude': telemetry?['latitude'],
            'longitude': telemetry?['longitude'],
            'last_ping': telemetry?['last_updated'],
          };
        }).toList();
      });
    });
  }

  void _subscribeToLiveLocations() {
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
            'latitude': _parseCoord(loc['latitude']),
            'longitude': _parseCoord(loc['longitude']),
            'speed_kmh': isActive ? _parseSpeedKmh(loc) : 0.0,
            'last_updated': loc['last_updated'],
          };
        }
      }

      if (_fleetDrivers.isEmpty) return;

      setState(() {
        _fleetDrivers = _fleetDrivers.map((driver) {
          final dId = driver['id'].toString();
          final bool isOnDuty = driver['is_active'] == true;
          final telemetry = _driverTelemetryMap[dId];
          return <String, dynamic>{
            ...driver,
            'speed_kmh': isOnDuty ? (telemetry?['speed_kmh'] ?? 0.0) : 0.0,
            'latitude': telemetry?['latitude'] ?? driver['latitude'],
            'longitude': telemetry?['longitude'] ?? driver['longitude'],
            'last_ping': telemetry?['last_updated'] ?? driver['last_ping'],
          };
        }).toList();
      });
    });
  }

  void _subscribeToDriverReports() {
    _reportsStream?.cancel();
    final operatorId = _supabase.auth.currentUser?.id;
    if (operatorId == null) return;

    _reportsStream = _supabase
        .from('driver_reports')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .listen((rows) {
          if (!mounted) return;
          final fleetIds =
              _fleetDrivers.map((d) => d['id'].toString()).toSet();

          final filtered = rows.where((r) {
            final rOpId = r['operator_id']?.toString();
            final rDriverId = r['driver_id']?.toString();
            if (rOpId != null && rOpId == operatorId) return true;
            if (rDriverId != null && fleetIds.contains(rDriverId)) return true;
            return fleetIds.isEmpty && rOpId == null;
          }).toList();

          setState(() {
            _driverReports = filtered.map((r) => _enrichReport(r)).toList();
          });
        }, onError: (e) {
          debugPrint('Driver reports stream fallback: $e');
        });
  }

  DriverRecord _enrichReport(DriverRecord rawReport) {
    final driverId = rawReport['driver_id']?.toString() ?? '';
    final matchedDriver = _fleetDrivers.cast<DriverRecord?>().firstWhere(
          (d) => d?['id']?.toString() == driverId,
          orElse: () => null,
        );

    final driverName = rawReport['driver_name']?.toString().trim() ??
        matchedDriver?['full_name']?.toString() ??
        'Fleet Driver';
    final plate = rawReport['jeep_plate_number']?.toString().trim() ??
        rawReport['plate_number']?.toString().trim() ??
        matchedDriver?['jeep_plate_number']?.toString() ??
        'No Plate';
    final rawRoute = rawReport['route_code']?.toString() ??
        matchedDriver?['designated_route_code']?.toString() ??
        '';
    final cleanRoute = _normalizeRouteCode(rawRoute);

    return <String, dynamic>{
      ...rawReport,
      'resolved_driver_name': driverName,
      'resolved_plate': plate,
      'resolved_route_code': cleanRoute,
    };
  }

  Future<void> _fetchDriverReports(
      String operatorId, List<DriverRecord> driversList) async {
    try {
      final driverIds = driversList.map((d) => d['id'].toString()).toList();
      List<dynamic> rawReports = [];

      if (driverIds.isNotEmpty) {
        try {
          rawReports = await _supabase
              .from('driver_reports')
              .select('*')
              .or('operator_id.eq.$operatorId,driver_id.in.(${driverIds.join(',')})')
              .order('created_at', ascending: false);
        } catch (_) {
          rawReports = await _supabase
              .from('driver_reports')
              .select('*')
              .inFilter('driver_id', driverIds)
              .order('created_at', ascending: false);
        }
      } else {
        try {
          rawReports = await _supabase
              .from('driver_reports')
              .select('*')
              .eq('operator_id', operatorId)
              .order('created_at', ascending: false);
        } catch (_) {
          rawReports = [];
        }
      }

      if (mounted) {
        setState(() {
          _driverReports = rawReports
              .map((r) => _enrichReport(DriverRecord.from(r)))
              .toList();
        });
      }
    } catch (e) {
      debugPrint('Error fetching driver_reports: $e');
    }
  }

  Future<void> _toggleReportStatus(DriverRecord report) async {
    final reportId = report['id'];
    if (reportId == null) return;

    final bool currentlyResolved = _isReportResolved(report);
    final String nextStatus = currentlyResolved ? 'open' : 'resolved';

    try {
      await _supabase
          .from('driver_reports')
          .update({'status': nextStatus}).eq('id', reportId);

      if (!mounted) return;
      setState(() {
        _driverReports = _driverReports.map((r) {
          if (r['id'] == reportId) {
            return <String, dynamic>{...r, 'status': nextStatus};
          }
          return r;
        }).toList();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              currentlyResolved ? _accentAmber : const Color(0xFF15803D),
          content: Text(
            currentlyResolved
                ? 'Report reopened for monitoring.'
                : 'Driver report marked as resolved.',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            'Could not update report status: $e',
            style: const TextStyle(fontSize: 15),
          ),
        ),
      );
    }
  }

  Future<void> _fetchFleetData() async {
    setState(() => _isLoading = true);
    final operatorId = _supabase.auth.currentUser?.id;

    if (operatorId == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final RouteLookup loadedRoutes =
          Map<String, String>.from(_defaultRoutes);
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
        debugPrint('Routes fetch fallback used: $e');
      }

      List<dynamic> driverProfiles;
      try {
        driverProfiles = await _supabase
            .from('users')
            .select('''
              id,
              full_name,
              jeep_plate_number,
              license_number,
              designated_route_code,
              max_capacity,
              has_iot_hardware
            ''')
            .eq('operator_id', operatorId)
            .eq('role', 'driver')
            .order('full_name');
      } catch (_) {
        driverProfiles = await _supabase
            .from('users')
            .select('''
              id,
              full_name,
              jeep_plate_number,
              license_number,
              designated_route_code,
              max_capacity
            ''')
            .eq('operator_id', operatorId)
            .eq('role', 'driver')
            .order('full_name');
      }

      final driversList = List<DriverRecord>.from(driverProfiles);

      final Map<String, DriverRecord> sessionMap = {};
      if (driversList.isNotEmpty) {
        final driverIds = driversList.map((d) => d['id'].toString()).toList();
        List<dynamic> liveSessions;
        try {
          liveSessions = await _supabase
              .from('active_driver_sessions')
              .select(
                  'driver_id, duty_status, route_code, direction, occupied_seats, max_capacity, has_iot_hardware')
              .inFilter('driver_id', driverIds);
        } catch (_) {
          liveSessions = await _supabase
              .from('active_driver_sessions')
              .select(
                  'driver_id, duty_status, route_code, occupied_seats, max_capacity')
              .inFilter('driver_id', driverIds);
        }

        for (final session in liveSessions) {
          sessionMap[session['driver_id'].toString()] =
              DriverRecord.from(session);
        }

        try {
          final liveLocations = await _supabase
              .from('driver_locations')
              .select(
                  'driver_id, latitude, longitude, speed, is_active, last_updated')
              .inFilter('driver_id', driverIds);

          for (final loc in liveLocations) {
            final dId = loc['driver_id'].toString();
            final isActive = loc['is_active'] == true;
            _driverTelemetryMap[dId] = {
              'latitude': _parseCoord(loc['latitude']),
              'longitude': _parseCoord(loc['longitude']),
              'speed_kmh': isActive ? _parseSpeedKmh(loc) : 0.0,
              'last_updated': loc['last_updated'],
            };
          }
        } catch (e) {
          debugPrint('Initial location/speed lookup skipped: $e');
        }
      }

      final List<DriverRecord> combinedData = driversList.map((driverMap) {
        final driverId = driverMap['id'].toString();
        final liveSession = sessionMap[driverId];
        final telemetry = _driverTelemetryMap[driverId];
        final bool isOnDuty =
            liveSession?['duty_status']?.toString().toLowerCase() == 'on_duty';

        final designatedCode = _normalizeRouteCode(
            driverMap['designated_route_code']?.toString() ?? '');
        final capacity = (driverMap['max_capacity'] as num?)?.toInt() ??
            (liveSession?['max_capacity'] as num?)?.toInt() ??
            16;
        final bool hasHardware = driverMap['has_iot_hardware'] == true ||
            liveSession?['has_iot_hardware'] == true;

        return <String, dynamic>{
          ...driverMap,
          'is_active': isOnDuty,
          'designated_route_code': designatedCode,
          'direction': liveSession?['direction']?.toString() ?? 'outbound',
          'occupied_seats':
              (liveSession?['occupied_seats'] as num?)?.toInt() ?? 0,
          'max_capacity': capacity,
          'has_iot_hardware': hasHardware,
          'speed_kmh': isOnDuty ? (telemetry?['speed_kmh'] ?? 0.0) : 0.0,
          'latitude': telemetry?['latitude'],
          'longitude': telemetry?['longitude'],
          'last_ping': telemetry?['last_updated'],
        };
      }).toList();

      List<dynamic> invitesRes;
      try {
        invitesRes = await _supabase
            .from('driver_invites')
            .select('''
              id,
              driver_name,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              has_iot_hardware,
              status
            ''')
            .eq('operator_id', operatorId)
            .eq('status', 'pending')
            .order('created_at', ascending: false);
      } catch (_) {
        invitesRes = await _supabase
            .from('driver_invites')
            .select('''
              id,
              driver_name,
              jeep_plate_number,
              designated_route_code,
              max_capacity,
              status
            ''')
            .eq('operator_id', operatorId)
            .eq('status', 'pending')
            .order('created_at', ascending: false);
      }

      if (mounted) {
        setState(() {
          _routesMap = loadedRoutes;
          _fleetDrivers = combinedData;
          _pendingInvites = List<DriverRecord>.from(invitesRes);
        });
      }

      _subscribeToOffDutyNotifications();
      await Future.wait([
        _fetchDriverReports(operatorId, combinedData),
        _fetchOffDutyNotifications(),
      ]);
    } catch (e) {
      debugPrint("Error fetching fleet data: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error loading fleet data: $e',
              style: const TextStyle(fontSize: 15),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _confirmAndDeleteDriver(
    DriverRecord driver, {
    BuildContext? parentSheetContext,
  }) async {
    final String driverId = driver['id']?.toString() ?? '';
    if (driverId.isEmpty) return;

    final String driverName = driver['full_name']?.toString() ?? 'this driver';
    final String plate = driver['jeep_plate_number']?.toString() ?? 'No Plate';

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: _cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Colors.redAccent, width: 1.5),
        ),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded,
                color: Colors.redAccent, size: 28),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Delete Driver Account?',
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete $driverName ($plate)?\n\nThis will remove them from your fleet and delete their authentication login account.',
          style: const TextStyle(
            color: _textSecondary,
            fontSize: 15,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(
                color: _textSecondary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.delete_forever_rounded, size: 19),
            label: const Text(
              'Delete Permanently',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _supabase.rpc(
        'delete_driver_account',
        params: {'target_driver_id': driverId},
      );

      if (parentSheetContext != null && parentSheetContext.mounted) {
        Navigator.pop(parentSheetContext);
      }

      if (!mounted) return;
      setState(() {
        _fleetDrivers.removeWhere((d) => d['id']?.toString() == driverId);
        _driverTelemetryMap.remove(driverId);
        if (_focusedDriverId == driverId) {
          _focusedDriverId = null;
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            '$driverName and their login account were permanently deleted.',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            'Failed to delete driver account: $e',
            style: const TextStyle(fontSize: 15),
          ),
        ),
      );
    }
  }

  Future<void> _confirmAndDeleteInvite(DriverRecord invite) async {
    final inviteId = invite['id'];
    if (inviteId == null) return;

    final String driverName =
        invite['driver_name']?.toString() ?? 'this pending invite';

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: _cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Colors.redAccent, width: 1.5),
        ),
        title: const Text(
          'Cancel Driver Invite?',
          style: TextStyle(
            color: _textPrimary,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Delete the pending invite for $driverName?',
          style: const TextStyle(color: _textSecondary, fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text(
              'Keep',
              style: TextStyle(
                color: _textSecondary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text(
              'Delete Invite',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await _supabase.from('driver_invites').delete().eq('id', inviteId);
      if (!mounted) return;
      setState(() {
        _pendingInvites.removeWhere((i) => i['id'] == inviteId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF15803D),
          content: Text(
            'Pending driver invite deleted.',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            'Failed to delete invite: $e',
            style: const TextStyle(fontSize: 15),
          ),
        ),
      );
    }
  }

  void _focusDriverOnMap(DriverRecord driver) {
    final dId = driver['id']?.toString();
    final double? lat = _parseCoord(driver['latitude']);
    final double? lng = _parseCoord(driver['longitude']);

    setState(() {
      _focusedDriverId = dId;
      _selectedTabIndex = 1;
    });

    if (lat != null && lng != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _safeMoveFleetMap(LatLng(lat, lng), 16.0);
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _accentAmber,
          content: Text(
            'No GPS ping recorded yet for ${driver['jeep_plate_number'] ?? driver['full_name']}.',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
  }

  void _showEditDriverAssignmentSheet(DriverRecord driver) {
    final availableRoutes =
        _routesMap.isNotEmpty ? _routesMap : _defaultRoutes;

    String selectedRoute = _normalizeRouteCode(
        driver['designated_route_code']?.toString() ??
            availableRoutes.keys.first);
    if (!availableRoutes.containsKey(selectedRoute)) {
      selectedRoute = availableRoutes.keys.first;
    }

    final plateCtrl =
        TextEditingController(text: driver['jeep_plate_number'] ?? '');
    final capacityCtrl = TextEditingController(
        text: (driver['max_capacity'] ?? 16).toString());
    bool hasIotHardware = driver['has_iot_hardware'] == true;
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: _accentAmber, width: 1.5),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 22,
                right: 22,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 26,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Assign Unit Route • ${driver['full_name'] ?? 'Driver'}',
                            style: const TextStyle(
                              fontSize: 19.5,
                              fontWeight: FontWeight.w800,
                              color: _textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded,
                              color: _textSecondary, size: 26),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Each jeepney and driver is locked to one bidirectional route.',
                      style: TextStyle(
                        fontSize: 14,
                        color: _textSecondary,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: selectedRoute,
                      dropdownColor: _cardSurface,
                      style: const TextStyle(
                        color: _textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                      icon: const Icon(Icons.arrow_drop_down_rounded,
                          color: _glowGold, size: 28),
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Assigned Corridor (Bidirectional)',
                        labelStyle: const TextStyle(
                          color: _textSecondary,
                          fontSize: 14.5,
                        ),
                        filled: true,
                        fillColor: _inputSurface,
                        prefixIcon: const Icon(Icons.swap_horiz_rounded,
                            color: _glowGold, size: 24),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide:
                              const BorderSide(color: _glowGold, width: 1.5),
                        ),
                      ),
                      items: availableRoutes.entries.map((e) {
                        return DropdownMenuItem<String>(
                          value: e.key,
                          child: Text(e.value, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setSheetState(() => selectedRoute = val);
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: plateCtrl,
                            style: const TextStyle(
                              color: _textPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                            textCapitalization: TextCapitalization.characters,
                            decoration: InputDecoration(
                              labelText: 'Plate Number',
                              labelStyle: const TextStyle(
                                color: _textSecondary,
                                fontSize: 14,
                              ),
                              filled: true,
                              fillColor: _inputSurface,
                              prefixIcon: const Icon(
                                  Icons.directions_bus_filled_rounded,
                                  color: _glowGold,
                                  size: 22),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                    color: _glowGold, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: capacityCtrl,
                            style: const TextStyle(
                              color: _textPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'Max Seats',
                              labelStyle: const TextStyle(
                                color: _textSecondary,
                                fontSize: 14,
                              ),
                              filled: true,
                              fillColor: _inputSurface,
                              prefixIcon: const Icon(Icons.event_seat_rounded,
                                  color: _glowGold, size: 22),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                    color: _glowGold, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: _inputSurface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: hasIotHardware
                              ? Colors.lightBlueAccent.withValues(alpha: 0.75)
                              : _accentAmber.withValues(alpha: 0.5),
                          width: 1.3,
                        ),
                      ),
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: Icon(
                          hasIotHardware
                              ? Icons.sensors_rounded
                              : Icons.phone_android_rounded,
                          color: hasIotHardware
                              ? Colors.lightBlueAccent
                              : _glowGold,
                          size: 26,
                        ),
                        title: const Text(
                          'ESP32 Passenger Sensor Installed',
                          style: TextStyle(
                            color: _textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            hasIotHardware
                                ? 'Prototype Mode: Auto-counts seats via ESP32 BLE.'
                                : 'Standard Mode: Phone-only GPS with quick load buttons.',
                            style: const TextStyle(
                              color: _textSecondary,
                              fontSize: 13.5,
                              height: 1.3,
                            ),
                          ),
                        ),
                        value: hasIotHardware,
                        activeThumbColor: Colors.lightBlueAccent,
                        onChanged: (val) =>
                            setSheetState(() => hasIotHardware = val),
                      ),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _accentAmber,
                          foregroundColor: Colors.white,
                          elevation: 3,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        onPressed: isSaving
                            ? null
                            : () async {
                                setSheetState(() => isSaving = true);
                                final parsedCap =
                                    (int.tryParse(capacityCtrl.text.trim()) ??
                                            16)
                                        .clamp(1, 40);
                                final updatedPlate =
                                    plateCtrl.text.trim().toUpperCase();
                                final driverId = driver['id'].toString();
                                final cleanRoute =
                                    _normalizeRouteCode(selectedRoute);
                                final nowIso =
                                    DateTime.now().toUtc().toIso8601String();

                                try {
                                  final userPayload = <String, dynamic>{
                                    'designated_route_code': cleanRoute,
                                    'jeep_plate_number': updatedPlate,
                                    'max_capacity': parsedCap,
                                    'allow_subroutes': false,
                                    'has_iot_hardware': hasIotHardware,
                                  };

                                  List<dynamic> updatedRows;
                                  try {
                                    updatedRows = await _supabase
                                        .from('users')
                                        .update(userPayload)
                                        .eq('id', driverId)
                                        .select('id');
                                  } catch (_) {
                                    userPayload.remove('has_iot_hardware');
                                    updatedRows = await _supabase
                                        .from('users')
                                        .update(userPayload)
                                        .eq('id', driverId)
                                        .select('id');
                                  }

                                  if (updatedRows.isEmpty) {
                                    throw Exception(
                                        'Update blocked by database permissions (RLS).');
                                  }

                                  final telemetryUpdate = <String, dynamic>{
                                    'route_code': cleanRoute,
                                    'max_capacity': parsedCap,
                                    'has_iot_hardware': hasIotHardware,
                                    'last_updated': nowIso,
                                  };

                                  try {
                                    await _supabase
                                        .from('active_driver_sessions')
                                        .update(telemetryUpdate)
                                        .eq('driver_id', driverId);

                                    await _supabase
                                        .from('driver_locations')
                                        .update(telemetryUpdate)
                                        .eq('driver_id', driverId);
                                  } catch (_) {
                                    telemetryUpdate.remove('has_iot_hardware');
                                    await _supabase
                                        .from('active_driver_sessions')
                                        .update(telemetryUpdate)
                                        .eq('driver_id', driverId);

                                    await _supabase
                                        .from('driver_locations')
                                        .update(telemetryUpdate)
                                        .eq('driver_id', driverId);
                                  }

                                  if (ctx.mounted) Navigator.pop(ctx);
                                  await _fetchFleetData();
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        backgroundColor: Color(0xFF15803D),
                                        content: Text(
                                          'Unit route & hardware mode synced to driver!',
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setSheetState(() => isSaving = false);
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        backgroundColor:
                                            const Color(0xFFDC2626),
                                        content: Text(
                                          'Failed to update: $e',
                                          style: const TextStyle(fontSize: 15),
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                        child: isSaving
                            ? const SizedBox(
                                height: 22,
                                width: 22,
                                child: CircularProgressIndicator(
                                    color: Colors.white, strokeWidth: 2.5),
                              )
                            : const Text(
                                'SAVE & LOCK UNIT SETTINGS',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15.5,
                                  letterSpacing: 0.5,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: BorderSide(
                            color: Colors.redAccent.withValues(alpha: 0.8),
                            width: 1.4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        icon: const Icon(Icons.delete_forever_rounded, size: 20),
                        label: const Text(
                          'DELETE DRIVER ACCOUNT',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            letterSpacing: 0.4,
                          ),
                        ),
                        onPressed: isSaving
                            ? null
                            : () => _confirmAndDeleteDriver(
                                  driver,
                                  parentSheetContext: ctx,
                                ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _handleLogout() async {
    await _supabase.auth.signOut();
    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  String _formatLoadLabel(int occupied, int capacity, bool hasHardware) {
    if (hasHardware) {
      return '$occupied / $capacity occupied';
    }
    if (occupied >= capacity) return 'Full Load';
    if (occupied >= (capacity * 0.5).round()) return 'Half Full';
    return 'Seats Available';
  }

  List<DriverRecord> get _filteredDrivers {
    return _fleetDrivers.where((driver) {
      final bool isActive = driver['is_active'] == true;
      if (_statusFilter == 'ON_DUTY' && !isActive) return false;
      if (_statusFilter == 'OFF_DUTY' && isActive) return false;

      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final name = (driver['full_name']?.toString() ?? '').toLowerCase();
        final plate =
            (driver['jeep_plate_number']?.toString() ?? '').toLowerCase();
        final rCode =
            (driver['designated_route_code']?.toString() ?? '').toLowerCase();
        final rName = (_routesMap[rCode] ?? '').toLowerCase();
        return name.contains(q) ||
            plate.contains(q) ||
            rCode.contains(q) ||
            rName.contains(q);
      }
      return true;
    }).toList();
  }

  List<DriverRecord> get _filteredReports {
    return _driverReports.where((report) {
      final bool resolved = _isReportResolved(report);
      if (_reportStatusFilter == 'OPEN' && resolved) return false;
      if (_reportStatusFilter == 'RESOLVED' && !resolved) return false;

      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final driverName =
            (report['resolved_driver_name']?.toString() ?? '').toLowerCase();
        final plate =
            (report['resolved_plate']?.toString() ?? '').toLowerCase();
        final type = (report['report_type']?.toString() ??
                report['category']?.toString() ??
                '')
            .toLowerCase();
        final message = (report['description']?.toString() ??
                report['message']?.toString() ??
                report['details']?.toString() ??
                '')
            .toLowerCase();
        return driverName.contains(q) ||
            plate.contains(q) ||
            type.contains(q) ||
            message.contains(q);
      }
      return true;
    }).toList();
  }

  Widget _buildNotificationBellButton() {
    final unreadCount = _unreadOffDutyAlerts.length;
    return IconButton(
      tooltip: 'Off-Duty Notifications',
      onPressed: _openOffDutyNotificationsSheet,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.notifications_rounded, color: _glowGold, size: 26),
          if (unreadCount > 0)
            Positioned(
              right: -5,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.redAccent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _cardSurface, width: 1.2),
                ),
                constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
                child: Text(
                  unreadCount > 99 ? '99+' : '$unreadCount',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildUnreadOffDutyBanner() {
    final unreadList = _unreadOffDutyAlerts;
    if (unreadList.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _glowGold, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notifications_active_rounded,
                  color: _glowGold, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Off-Duty Alerts (${unreadList.length})',
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: _openOffDutyNotificationsSheet,
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'View All',
                  style: TextStyle(
                    color: _glowGold,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...unreadList.take(2).map((alert) {
            final text = _formatOffDutyAlertText(alert);
            final timeStr = _formatRelativeTime(alert['created_at']);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _inputSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.12),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text,
                          style: const TextStyle(
                            color: _textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          timeStr,
                          style: const TextStyle(
                            color: _textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _glowGold,
                      side: BorderSide(
                          color: _glowGold.withValues(alpha: 0.75)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.map_rounded, size: 15),
                    label: const Text(
                      'Check Map',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: () => _openOffDutyMapDialog(alert),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int activeCount =
        _fleetDrivers.where((d) => d['is_active'] == true).length;
    final int overspeedCount = _fleetDrivers
        .where((d) =>
            d['is_active'] == true &&
            ((d['speed_kmh'] as num?)?.toDouble() ?? 0.0) > 60.0)
        .length;
    final int openReportsCount =
        _driverReports.where((r) => !_isReportResolved(r)).length;

    final filteredList = _filteredDrivers;
    final filteredReportsList = _filteredReports;

    return Scaffold(
      backgroundColor: _bgObsidian,
      appBar: AppBar(
        title: const Text(
          'Operator Dashboard',
          style: TextStyle(
            color: _textPrimary,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        backgroundColor: _cardSurface,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.5),
          child: Container(
            height: 1.5,
            color: _accentAmber.withValues(alpha: 0.55),
          ),
        ),
        actions: [
          _buildNotificationBellButton(),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: _glowGold, size: 26),
            tooltip: 'Refresh Fleet & Reports',
            onPressed: _fetchFleetData,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded,
                color: _textSecondary, size: 25),
            tooltip: 'Log Out',
            onPressed: _handleLogout,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(
                color: _accentAmber,
                strokeWidth: 3.5,
              ),
            )
          : RefreshIndicator(
              onRefresh: _fetchFleetData,
              color: _accentAmber,
              backgroundColor: _cardSurface,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 108),
                children: [
                  _buildFleetSummaryCards(
                      activeCount, _fleetDrivers.length, openReportsCount),

                  _buildUnreadOffDutyBanner(),

                  if (overspeedCount > 0) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Colors.redAccent,
                          width: 1.4,
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.speed_rounded,
                              color: Colors.redAccent, size: 24),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Overspeeding Alert: $overspeedCount active unit${overspeedCount == 1 ? '' : 's'} exceeding 60 km/h',
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),

                  _buildPrimaryTabSwitcher(openReportsCount),
                  const SizedBox(height: 16),

                  if (_selectedTabIndex == 0) ...[
                    _buildSearchAndFilterBar(activeCount, _fleetDrivers.length),
                    const SizedBox(height: 20),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Driver Roster & Live Fleet',
                            style: TextStyle(
                              fontSize: 18.5,
                              fontWeight: FontWeight.w800,
                              color: _textPrimary,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: _cardSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Text(
                            '${filteredList.length} shown',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: _textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    if (_fleetDrivers.isEmpty)
                      _buildEmptyStateView()
                    else if (filteredList.isEmpty)
                      _buildNoFilterMatchView()
                    else
                      ...filteredList.map((driver) => _buildDriverCard(driver)),

                    if (_pendingInvites.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      const Text(
                        'Pending Admin Approval',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: _textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ..._pendingInvites
                          .map((invite) => _buildPendingInviteCard(invite)),
                    ],
                  ] else if (_selectedTabIndex == 1) ...[
                    _buildFleetSecurityMapSection(),
                  ] else ...[
                    _buildReportsFilterBar(
                        openReportsCount, _driverReports.length),
                    const SizedBox(height: 20),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Submitted Driver Reports',
                            style: TextStyle(
                              fontSize: 18.5,
                              fontWeight: FontWeight.w800,
                              color: _textPrimary,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: _cardSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Text(
                            '${filteredReportsList.length} shown',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: _textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    if (_driverReports.isEmpty)
                      _buildEmptyReportsView()
                    else if (filteredReportsList.isEmpty)
                      _buildNoReportsFilterMatchView()
                    else
                      ...filteredReportsList
                          .map((report) => _buildDriverReportCard(report)),
                  ],
                ],
              ),
            ),
      floatingActionButton: _selectedTabIndex == 0
          ? FloatingActionButton.extended(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (context) => const OperatorInviteScreen()),
                );
                if (!mounted) return;
                _fetchFleetData();
              },
              backgroundColor: _accentAmber,
              elevation: 4,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30),
                side: const BorderSide(color: _glowGold, width: 1.2),
              ),
              icon: const Icon(Icons.person_add_rounded,
                  color: Colors.white, size: 24),
              label: const Text(
                'INVITE DRIVER',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildPrimaryTabSwitcher(int openReportsCount) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.55),
          width: 1.4,
        ),
      ),
      child: Row(
        children: [
          _buildSegmentTab(
            index: 0,
            icon: Icons.directions_bus_filled_rounded,
            label: 'Fleet',
          ),
          const SizedBox(width: 4),
          _buildSegmentTab(
            index: 1,
            icon: Icons.map_rounded,
            label: 'Live Map',
          ),
          const SizedBox(width: 4),
          _buildSegmentTab(
            index: 2,
            icon: Icons.report_problem_rounded,
            label: 'Reports',
            badgeCount: openReportsCount,
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentTab({
    required int index,
    required IconData icon,
    required String label,
    int badgeCount = 0,
  }) {
    final bool selected = _selectedTabIndex == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _selectedTabIndex = index;
            if (index != 1) _isFleetMapReady = false;
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? _accentAmber : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? Colors.white : _textSecondary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : _textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white : Colors.redAccent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: TextStyle(
                      color: selected ? _accentAmber : Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFleetSecurityMapSection() {
    final driversWithLocation = _fleetDrivers.where((d) {
      return _parseCoord(d['latitude']) != null &&
          _parseCoord(d['longitude']) != null;
    }).toList();

    DriverRecord? selectedDriver;
    if (driversWithLocation.isNotEmpty) {
      selectedDriver = driversWithLocation.firstWhere(
        (d) => d['id']?.toString() == _focusedDriverId,
        orElse: () => driversWithLocation.first,
      );
    }

    final LatLng initialCenter = selectedDriver != null
        ? LatLng(
            _parseCoord(selectedDriver['latitude'])!,
            _parseCoord(selectedDriver['longitude'])!,
          )
        : _defaultMapCenter;

    final String activeRouteCode = _normalizeRouteCode(
      selectedDriver?['designated_route_code']?.toString() ?? '',
    );
    final List<LatLng>? activeRoutePolyline =
        _franchisePolylines[activeRouteCode];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Live Fleet Security Tracker',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: _textPrimary,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _cardSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.greenAccent.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                '${driversWithLocation.length}/${_fleetDrivers.length} GPS pinned',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.greenAccent,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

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
                mapController: _fleetMapController,
                options: MapOptions(
                  initialCenter: initialCenter,
                  initialZoom: 13.5,
                  onMapReady: () {
                    if (mounted) {
                      setState(() => _isFleetMapReady = true);
                    }
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.geojeeps.tracker',
                  ),
                  if (activeRoutePolyline != null &&
                      activeRoutePolyline.length >= 2)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: activeRoutePolyline,
                          strokeWidth: 4.5,
                          color: _glowGold.withValues(alpha: 0.75),
                          strokeCap: StrokeCap.round,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: driversWithLocation.map((driver) {
                      final dId = driver['id'].toString();
                      final lat = _parseCoord(driver['latitude'])!;
                      final lng = _parseCoord(driver['longitude'])!;
                      final bool isActive = driver['is_active'] == true;
                      final double speed =
                          (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
                      final bool isOverspeed = isActive && speed > 60.0;
                      final bool isSelected =
                          selectedDriver?['id']?.toString() == dId;
                      final String plate =
                          driver['jeep_plate_number']?.toString() ?? 'UNIT';

                      final Color markerColor = isOverspeed
                          ? Colors.redAccent
                          : (isActive ? Colors.greenAccent : _glowGold);

                      return Marker(
                        point: LatLng(lat, lng),
                        width: 112,
                        height: 68,
                        child: GestureDetector(
                          onTap: () {
                            setState(() => _focusedDriverId = dId);
                            _safeMoveFleetMap(LatLng(lat, lng), 16.0);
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

              Positioned(
                top: 10,
                left: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _bgObsidian.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 10, color: Colors.greenAccent),
                      SizedBox(width: 4),
                      Text(
                        'On Duty',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 10),
                      Icon(Icons.circle, size: 10, color: _glowGold),
                      SizedBox(width: 4),
                      Text(
                        'Last Known',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 12,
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

        if (_fleetDrivers.isNotEmpty) ...[
          const Text(
            'Select Unit to Locate:',
            style: TextStyle(
              color: _textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _fleetDrivers.map((driver) {
                final dId = driver['id'].toString();
                final plate =
                    driver['jeep_plate_number']?.toString() ?? 'No Plate';
                final bool isSelected = selectedDriver?['id']?.toString() == dId;
                final bool isActive = driver['is_active'] == true;

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(
                      Icons.directions_bus_rounded,
                      size: 16,
                      color: isSelected
                          ? Colors.white
                          : (isActive ? Colors.greenAccent : _glowGold),
                    ),
                    label: Text(
                      plate,
                      style: TextStyle(
                        color: isSelected ? Colors.white : _textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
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

        if (selectedDriver != null)
          _buildSelectedVehicleSecurityCard(selectedDriver)
        else
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _accentAmber.withValues(alpha: 0.5),
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.gps_off_rounded, color: _glowGold, size: 28),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No GPS coordinates recorded yet. Once a driver goes ON DUTY, their live jeepney position will appear here.',
                    style: TextStyle(
                      color: _textSecondary,
                      fontSize: 14.5,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSelectedVehicleSecurityCard(DriverRecord driver) {
    final bool isActive = driver['is_active'] == true;
    final String plate = driver['jeep_plate_number'] ?? 'No Plate';
    final String name = driver['full_name'] ?? 'Driver';
    final double? lat = _parseCoord(driver['latitude']);
    final double? lng = _parseCoord(driver['longitude']);
    final double speed = (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final int occupied = (driver['occupied_seats'] as num?)?.toInt() ?? 0;
    final int capacity = (driver['max_capacity'] as num?)?.toInt() ?? 16;
    final bool hasHardware = driver['has_iot_hardware'] == true;
    final String lastPing = _formatRelativeTime(driver['last_ping']);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isActive
              ? Colors.greenAccent.withValues(alpha: 0.7)
              : _glowGold.withValues(alpha: 0.6),
          width: 1.4,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.security_rounded, color: _glowGold, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$plate • $name',
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                isActive ? 'LIVE GPS' : 'LAST SEEN: $lastPing',
                style: TextStyle(
                  color: isActive ? Colors.greenAccent : _glowGold,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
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
            'Speed: ${speed.toStringAsFixed(1)} km/h  •  Load: ${_formatLoadLabel(occupied, capacity, hasHardware)}',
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

  Widget _buildSearchAndFilterBar(int activeCount, int totalCount) {
    final int offDutyCount = (totalCount - activeCount).clamp(0, totalCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchCtrl,
          style: const TextStyle(
            color: _textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w500,
          ),
          onChanged: (val) => setState(() => _searchQuery = val),
          decoration: InputDecoration(
            hintText: 'Search driver, plate number, or route...',
            hintStyle: TextStyle(
              color: _textSecondary.withValues(alpha: 0.55),
              fontSize: 15,
            ),
            filled: true,
            fillColor: _cardSurface,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            prefixIcon:
                const Icon(Icons.search_rounded, color: _glowGold, size: 24),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded,
                        color: _textSecondary, size: 22),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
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
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildStatusFilterChip('ALL', 'All ($totalCount)'),
              const SizedBox(width: 8),
              _buildStatusFilterChip('ON_DUTY', 'On Duty ($activeCount)'),
              const SizedBox(width: 8),
              _buildStatusFilterChip('OFF_DUTY', 'Off Duty ($offDutyCount)'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReportsFilterBar(int openCount, int totalCount) {
    final int resolvedCount = (totalCount - openCount).clamp(0, totalCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchCtrl,
          style: const TextStyle(
            color: _textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w500,
          ),
          onChanged: (val) => setState(() => _searchQuery = val),
          decoration: InputDecoration(
            hintText: 'Search report type, driver, plate, or notes...',
            hintStyle: TextStyle(
              color: _textSecondary.withValues(alpha: 0.55),
              fontSize: 15,
            ),
            filled: true,
            fillColor: _cardSurface,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            prefixIcon:
                const Icon(Icons.search_rounded, color: _glowGold, size: 24),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded,
                        color: _textSecondary, size: 22),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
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
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildReportStatusChip('ALL', 'All Reports ($totalCount)'),
              const SizedBox(width: 8),
              _buildReportStatusChip('OPEN', 'Open ($openCount)'),
              const SizedBox(width: 8),
              _buildReportStatusChip('RESOLVED', 'Resolved ($resolvedCount)'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatusFilterChip(String code, String label) {
    final bool selected = _statusFilter == code;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : _textSecondary,
          fontSize: 14,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      selected: selected,
      selectedColor: _accentAmber,
      backgroundColor: _cardSurface,
      side: BorderSide(
        color: selected ? _glowGold : _accentAmber.withValues(alpha: 0.55),
        width: 1.3,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onSelected: (_) => setState(() => _statusFilter = code),
    );
  }

  Widget _buildReportStatusChip(String code, String label) {
    final bool selected = _reportStatusFilter == code;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : _textSecondary,
          fontSize: 14,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      selected: selected,
      selectedColor: _accentAmber,
      backgroundColor: _cardSurface,
      side: BorderSide(
        color: selected ? _glowGold : _accentAmber.withValues(alpha: 0.55),
        width: 1.3,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onSelected: (_) => setState(() => _reportStatusFilter = code),
    );
  }

  Widget _buildFleetSummaryCards(int active, int total, int openReports) {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
            decoration: BoxDecoration(
              color: _accentAmber,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _glowGold, width: 1.4),
              boxShadow: [
                BoxShadow(
                  color: _accentAmber.withValues(alpha: 0.3),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Column(
              children: [
                const Text(
                  'Active Units',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '$active',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
            decoration: BoxDecoration(
              color: _cardSurface,
              border: Border.all(
                color: _accentAmber.withValues(alpha: 0.7),
                width: 1.5,
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                const Text(
                  'Total Fleet',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _textSecondary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '$total',
                  style: const TextStyle(
                    color: _glowGold,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _selectedTabIndex = 2),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
              decoration: BoxDecoration(
                color: openReports > 0
                    ? Colors.redAccent.withValues(alpha: 0.16)
                    : _cardSurface,
                border: Border.all(
                  color: openReports > 0
                      ? Colors.redAccent
                      : _accentAmber.withValues(alpha: 0.7),
                  width: 1.5,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Text(
                    'Open Reports',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: openReports > 0
                          ? Colors.redAccent
                          : _textSecondary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '$openReports',
                    style: TextStyle(
                      color:
                          openReports > 0 ? Colors.redAccent : _textPrimary,
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDriverCard(DriverRecord driver) {
    final bool isActive = driver['is_active'] ?? false;
    final bool hasHardware = driver['has_iot_hardware'] == true;
    final String plate = driver['jeep_plate_number'] ?? 'No Plate Assigned';
    final String designatedCode = driver['designated_route_code'] ?? '';
    final String routeDisplay = designatedCode.isEmpty
        ? 'No Route Assigned'
        : (_routesMap[designatedCode] ??
            _formatFallbackRouteCode(designatedCode));
    final int occupied = driver['occupied_seats'] ?? 0;
    final int capacity = driver['max_capacity'] ?? 16;
    final double speedKmh = (driver['speed_kmh'] as num?)?.toDouble() ?? 0.0;
    final bool isOverspeeding = isActive && speedKmh > 60.0;
    final bool hasGps = _parseCoord(driver['latitude']) != null &&
        _parseCoord(driver['longitude']) != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 14.0),
      padding: const EdgeInsets.all(18.0),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isOverspeeding
              ? Colors.redAccent
              : (isActive
                  ? Colors.greenAccent.withValues(alpha: 0.75)
                  : _accentAmber.withValues(alpha: 0.6)),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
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
                    color: isOverspeeding
                        ? Colors.redAccent
                        : (isActive ? Colors.greenAccent : _glowGold),
                    width: 1.4,
                  ),
                ),
                child: Icon(
                  Icons.directions_bus_filled_rounded,
                  size: 28,
                  color: isOverspeeding
                      ? Colors.redAccent
                      : (isActive ? Colors.greenAccent : _glowGold),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      driver['full_name'] ?? 'Driver Name Missing',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: _textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Plate: $plate',
                      style: const TextStyle(
                        color: _glowGold,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isActive
                          ? _formatLoadLabel(occupied, capacity, hasHardware)
                          : '$capacity max seats',
                      style: const TextStyle(
                        color: _textSecondary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: isActive
                      ? Colors.green.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isActive ? Colors.greenAccent : Colors.white38,
                    width: 1.3,
                  ),
                ),
                child: Text(
                  isActive ? 'ON DUTY' : 'OFF DUTY',
                  style: TextStyle(
                    color: isActive ? Colors.greenAccent : _textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isActive)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isOverspeeding
                        ? Colors.redAccent.withValues(alpha: 0.22)
                        : Colors.tealAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color:
                          isOverspeeding ? Colors.redAccent : Colors.tealAccent,
                      width: 1.3,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.speed_rounded,
                        size: 15,
                        color: isOverspeeding
                            ? Colors.redAccent
                            : Colors.tealAccent,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${speedKmh.toStringAsFixed(1)} km/h',
                        style: TextStyle(
                          color: isOverspeeding
                              ? Colors.redAccent
                              : Colors.tealAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: hasHardware
                      ? Colors.lightBlueAccent.withValues(alpha: 0.2)
                      : Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        hasHardware ? Colors.lightBlueAccent : Colors.white38,
                    width: 1.3,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hasHardware
                          ? Icons.sensors_rounded
                          : Icons.smartphone_rounded,
                      size: 15,
                      color: hasHardware
                          ? Colors.lightBlueAccent
                          : _textPrimary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      hasHardware ? 'ESP32 SENSOR' : 'GPS ONLY',
                      style: TextStyle(
                        color: hasHardware
                            ? Colors.lightBlueAccent
                            : _textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          Divider(height: 24, color: Colors.white.withValues(alpha: 0.14)),

          Row(
            children: [
              Icon(
                designatedCode.isEmpty
                    ? Icons.warning_amber_rounded
                    : Icons.swap_horiz_rounded,
                size: 20,
                color: _glowGold,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  routeDisplay,
                  style: TextStyle(
                    color: designatedCode.isEmpty ? _glowGold : _textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor:
                        hasGps ? Colors.greenAccent : _textSecondary,
                    side: BorderSide(
                      color: hasGps
                          ? Colors.greenAccent.withValues(alpha: 0.8)
                          : Colors.white30,
                      width: 1.3,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.my_location_rounded, size: 17),
                  label: Text(
                    hasGps ? 'Track on Map' : 'No GPS Ping',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: () => _focusDriverOnMap(driver),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _glowGold,
                    side: BorderSide(
                      color: _glowGold.withValues(alpha: 0.75),
                      width: 1.3,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.edit_rounded, size: 17),
                  label: const Text(
                    'Assign / Edit',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: () => _showEditDriverAssignmentSheet(driver),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDriverReportCard(DriverRecord report) {
    final bool isResolved = _isReportResolved(report);
    final String driverName =
        report['resolved_driver_name']?.toString() ?? 'Fleet Driver';
    final String plate = report['resolved_plate']?.toString() ?? 'No Plate';
    final String routeCode = report['resolved_route_code']?.toString() ?? '';
    final String routeDisplay = routeCode.isEmpty
        ? 'Unassigned Route'
        : (_routesMap[routeCode] ?? _formatFallbackRouteCode(routeCode));

    final String rawType = (report['report_type']?.toString() ??
            report['category']?.toString() ??
            report['incident_type']?.toString() ??
            'Incident Report')
        .trim();
    final String formattedType = rawType.isEmpty
        ? 'Incident Report'
        : rawType
            .replaceAll('_', ' ')
            .split(' ')
            .map((w) => w.isEmpty
                ? ''
                : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
            .join(' ');

    final String description = (report['description']?.toString() ??
            report['message']?.toString() ??
            report['details']?.toString() ??
            report['notes']?.toString() ??
            'No additional details provided.')
        .trim();

    final String timeLabel = _formatRelativeTime(report['created_at']);
    final num? lat = report['latitude'] as num?;
    final num? lng = report['longitude'] as num?;

    return Container(
      margin: const EdgeInsets.only(bottom: 14.0),
      padding: const EdgeInsets.all(18.0),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isResolved
              ? Colors.greenAccent.withValues(alpha: 0.55)
              : Colors.redAccent.withValues(alpha: 0.85),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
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
                    color: isResolved ? Colors.greenAccent : Colors.redAccent,
                    width: 1.4,
                  ),
                ),
                child: Icon(
                  isResolved
                      ? Icons.check_circle_outline_rounded
                      : Icons.report_problem_rounded,
                  size: 26,
                  color: isResolved ? Colors.greenAccent : Colors.redAccent,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formattedType,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17.5,
                        color: _textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$driverName  •  $plate',
                      style: const TextStyle(
                        color: _glowGold,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$routeDisplay  •  $timeLabel',
                      style: const TextStyle(
                        color: _textSecondary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: isResolved
                      ? Colors.green.withValues(alpha: 0.24)
                      : Colors.redAccent.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isResolved ? Colors.greenAccent : Colors.redAccent,
                    width: 1.3,
                  ),
                ),
                child: Text(
                  isResolved ? 'RESOLVED' : 'OPEN',
                  style: TextStyle(
                    color: isResolved ? Colors.greenAccent : Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _inputSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: Text(
              description,
              style: const TextStyle(
                color: _textPrimary,
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (lat != null && lng != null)
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.location_on_rounded,
                          size: 17, color: _glowGold),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
                          style: const TextStyle(
                            color: _textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                )
              else
                const Spacer(),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      isResolved ? _glowGold : Colors.greenAccent,
                  side: BorderSide(
                    color: isResolved
                        ? _glowGold.withValues(alpha: 0.75)
                        : Colors.greenAccent.withValues(alpha: 0.85),
                    width: 1.4,
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(
                  isResolved
                      ? Icons.refresh_rounded
                      : Icons.check_circle_rounded,
                  size: 18,
                ),
                label: Text(
                  isResolved ? 'Reopen Report' : 'Mark Resolved',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: () => _toggleReportStatus(report),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPendingInviteCard(DriverRecord invite) {
    final rCode =
        _normalizeRouteCode(invite['designated_route_code']?.toString() ?? '');
    final rName = _routesMap[rCode] ?? _formatFallbackRouteCode(rCode);
    final bool hasHardware = invite['has_iot_hardware'] == true;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.55),
          width: 1.3,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: _inputSurface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              hasHardware
                  ? Icons.sensors_rounded
                  : Icons.hourglass_top_rounded,
              color: hasHardware ? Colors.lightBlueAccent : _glowGold,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  invite['driver_name'] ?? 'Pending Driver',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16.5,
                    color: _textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Plate: ${invite['jeep_plate_number']} • ${invite['max_capacity'] ?? 16} Seats • ${hasHardware ? 'ESP32 Sensor' : 'GPS Only'}',
                  style: const TextStyle(
                    fontSize: 14,
                    color: _textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Route: ${rName.isEmpty ? 'Not specified' : rName}',
                  style: const TextStyle(
                    fontSize: 14,
                    color: _glowGold,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _accentAmber.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _glowGold, width: 1.2),
                ),
                child: const Text(
                  'PENDING',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _glowGold,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded,
                    color: Colors.redAccent, size: 22),
                tooltip: 'Cancel Invite',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: () => _confirmAndDeleteInvite(invite),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoFilterMatchView() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.45),
          width: 1.4,
        ),
      ),
      child: Column(
        children: [
          const Icon(Icons.filter_list_off_rounded,
              size: 48, color: _glowGold),
          const SizedBox(height: 12),
          const Text(
            'No matching drivers found.',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () {
              _searchCtrl.clear();
              setState(() {
                _searchQuery = '';
                _statusFilter = 'ALL';
              });
            },
            child: const Text(
              'Reset Filters',
              style: TextStyle(
                color: _glowGold,
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoReportsFilterMatchView() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.45),
          width: 1.4,
        ),
      ),
      child: Column(
        children: [
          const Icon(Icons.filter_list_off_rounded,
              size: 48, color: _glowGold),
          const SizedBox(height: 12),
          const Text(
            'No matching driver reports found.',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () {
              _searchCtrl.clear();
              setState(() {
                _searchQuery = '';
                _reportStatusFilter = 'ALL';
              });
            },
            child: const Text(
              'Reset Report Filters',
              style: TextStyle(
                color: _glowGold,
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyReportsView() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.5),
          width: 1.4,
        ),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.assignment_turned_in_outlined,
              size: 60, color: _glowGold),
          SizedBox(height: 14),
          Text(
            'No driver reports submitted yet.',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Incident, traffic, and vehicle reports submitted by your drivers will appear here in real time.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _textSecondary,
              fontSize: 15,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyStateView() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _accentAmber.withValues(alpha: 0.5),
          width: 1.4,
        ),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.group_outlined, size: 60, color: _glowGold),
          SizedBox(height: 14),
          Text(
            'No drivers registered yet.',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Tap "INVITE DRIVER" below to send your first driver invite.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _textSecondary,
              fontSize: 15,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}