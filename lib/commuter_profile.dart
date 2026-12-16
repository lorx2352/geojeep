import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'login_screen.dart';

typedef TripRecord = Map<String, dynamic>;

class CommuterProfileScreen extends StatefulWidget {
  const CommuterProfileScreen({super.key});

  @override
  State<CommuterProfileScreen> createState() => _CommuterProfileScreenState();
}

class _CommuterProfileScreenState extends State<CommuterProfileScreen> {
  final _supabase = Supabase.instance.client;

  // GeoJeep Dark Obsidian & Amber Palette
  static const Color _bgObsidian = Color(0xFF12151A);
  static const Color _cardSurface = Color(0xFF1C2026);
  static const Color _inputSurface = Color(0xFF252A32);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFF59E0B);

  String? _userEmail;
  String? _fullName;
  String _accountStatus = 'active';
  bool _isLoading = true;

  // Trip analytics & history
  int _totalTrips = 0;
  double _totalDistanceKm = 0.0;
  double _totalFareSpent = 0.0;
  List<TripRecord> _tripHistory = [];

  @override
  void initState() {
    super.initState();
    _loadProfileAndTrips();
  }

  Future<void> _loadProfileAndTrips() async {
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;

    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    _userEmail = user.email ?? 'No email found';

    try {
      // 1. Fetch commuter profile from public.users
      final userData = await _supabase
          .from('users')
          .select('full_name, email, account_status')
          .eq('id', user.id)
          .maybeSingle();

      // 2. Fetch commuter's trips + boarded jeepney plate number
      List<dynamic> tripsData;
      try {
        tripsData = await _supabase
            .from('passenger_trips')
            .select('''
              id,
              jeepney_id,
              status,
              discount_type,
              distance_km,
              fare_paid,
              created_at,
              completed_at,
              jeepneys (
                plate_number
              )
            ''')
            .eq('commuter_id', user.id)
            .order('created_at', ascending: false);
      } catch (_) {
        // Fallback if jeepneys foreign key relation isn't configured
        tripsData = await _supabase
            .from('passenger_trips')
            .select('''
              id,
              jeepney_id,
              plate_number,
              status,
              discount_type,
              distance_km,
              fare_paid,
              created_at,
              completed_at
            ''')
            .eq('commuter_id', user.id)
            .order('created_at', ascending: false);
      }

      final tripsList = List<TripRecord>.from(tripsData);

      int completedCount = 0;
      double sumDistance = 0.0;
      double sumFare = 0.0;

      for (final t in tripsList) {
        if (t['status']?.toString().toLowerCase() == 'completed') {
          completedCount++;
          sumDistance += (t['distance_km'] as num?)?.toDouble() ?? 0.0;
          sumFare += (t['fare_paid'] as num?)?.toDouble() ?? 0.0;
        }
      }

      if (mounted) {
        setState(() {
          _fullName = userData?['full_name']?.toString() ??
              user.userMetadata?['full_name']?.toString() ??
              'GeoJeep Commuter';
          _accountStatus =
              userData?['account_status']?.toString().toLowerCase() ?? 'active';
          _tripHistory = tripsList;
          _totalTrips = completedCount;
          _totalDistanceKm = sumDistance;
          _totalFareSpent = sumFare;
        });
      }
    } catch (e) {
      debugPrint('Error loading commuter profile: $e');
      if (mounted) {
        setState(() {
          _fullName ??=
              user.userMetadata?['full_name']?.toString() ?? 'GeoJeep Commuter';
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Extracts the boarded jeepney's plate number from the trip row
  String _extractPlateNumber(TripRecord trip) {
    final jeepneyObj = trip['jeepneys'];
    if (jeepneyObj is Map && jeepneyObj['plate_number'] != null) {
      final plate = jeepneyObj['plate_number'].toString().trim();
      if (plate.isNotEmpty) return plate;
    }

    final directPlate = trip['plate_number']?.toString().trim();
    if (directPlate != null && directPlate.isNotEmpty) {
      return directPlate;
    }

    return 'Unknown Plate';
  }

  /// Opens bottom sheet to edit commuter's full name in public.users
  void _showEditProfileSheet() {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;

    final nameCtrl = TextEditingController(text: _fullName ?? '');
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: _accentAmber.withValues(alpha: 0.45)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 24,
                right: 24,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Edit Commuter Profile',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nameCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Full Name',
                      labelStyle: const TextStyle(color: Colors.white60),
                      filled: true,
                      fillColor: _inputSurface,
                      prefixIcon: const Icon(Icons.person, color: _glowGold),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _accentAmber,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final updatedName = nameCtrl.text.trim();
                              if (updatedName.isEmpty) return;

                              setSheetState(() => isSaving = true);
                              try {
                                await _supabase.from('users').update({
                                  'full_name': updatedName,
                                }).eq('id', userId);

                                if (ctx.mounted) Navigator.pop(ctx);
                                await _loadProfileAndTrips();
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      backgroundColor: Colors.green,
                                      content: Text('Profile updated!'),
                                    ),
                                  );
                                }
                              } catch (e) {
                                setSheetState(() => isSaving = false);
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      backgroundColor: Colors.redAccent,
                                      content: Text('Update failed: $e'),
                                    ),
                                  );
                                }
                              }
                            },
                      child: isSaving
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                  color: Colors.white, strokeWidth: 2),
                            )
                          : const Text(
                              'SAVE CHANGES',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Opens bottom sheet displaying past passenger_trips with boarded plate number
  void _showRideHistorySheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: _accentAmber.withValues(alpha: 0.45)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (_, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Ride History',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: _tripHistory.isEmpty
                        ? const Center(
                            child: Text(
                              'No trips recorded yet.\nBoard a GeoJeep on the map to log your first ride!',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollController,
                            itemCount: _tripHistory.length,
                            itemBuilder: (_, index) {
                              final trip = _tripHistory[index];
                              final plateNumber = _extractPlateNumber(trip);
                              final status = trip['status']
                                      ?.toString()
                                      .toUpperCase() ??
                                  'COMPLETED';
                              final isOngoing = status == 'ONGOING';
                              final fare = (trip['fare_paid'] as num?)
                                      ?.toStringAsFixed(2) ??
                                  '0.00';
                              final dist = (trip['distance_km'] as num?)
                                      ?.toStringAsFixed(2) ??
                                  '0.00';
                              final discount =
                                  (trip['discount_type'] ?? 'regular')
                                      .toString()
                                      .toUpperCase();

                              String formattedDate = '';
                              if (trip['created_at'] != null) {
                                final dt = DateTime.tryParse(
                                        trip['created_at'].toString())
                                    ?.toLocal();
                                if (dt != null) {
                                  formattedDate =
                                      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
                                      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                                }
                              }

                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: _inputSurface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isOngoing
                                        ? Colors.greenAccent
                                            .withValues(alpha: 0.6)
                                        : Colors.white.withValues(alpha: 0.1),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: _cardSurface,
                                      child: Icon(
                                        Icons.directions_bus,
                                        color: isOngoing
                                            ? Colors.greenAccent
                                            : _glowGold,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: _accentAmber
                                                      .withValues(alpha: 0.18),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: _glowGold.withValues(
                                                        alpha: 0.5),
                                                  ),
                                                ),
                                                child: Text(
                                                  plateNumber,
                                                  style: const TextStyle(
                                                    color: _glowGold,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13,
                                                    letterSpacing: 0.6,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            '$dist km • $discount${formattedDate.isNotEmpty ? ' • $formattedDate' : ''}',
                                            style: const TextStyle(
                                              color: Colors.white60,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          isOngoing ? 'ACTIVE' : '₱$fare',
                                          style: TextStyle(
                                            color: isOngoing
                                                ? Colors.greenAccent
                                                : _glowGold,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          status,
                                          style: const TextStyle(
                                            color: Colors.white38,
                                            fontSize: 10,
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgObsidian,
      appBar: AppBar(
        title: const Text(
          'My Profile',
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
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: _glowGold),
            onPressed: _loadProfileAndTrips,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: _accentAmber))
          : RefreshIndicator(
              color: _accentAmber,
              backgroundColor: _cardSurface,
              onRefresh: _loadProfileAndTrips,
              child: ListView(
                padding: const EdgeInsets.all(20.0),
                children: [
                  // Profile Header Card
                  Container(
                    padding: const EdgeInsets.symmetric(
                        vertical: 26, horizontal: 20),
                    decoration: BoxDecoration(
                      color: _cardSurface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: _accentAmber.withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: _accentAmber, width: 2),
                          ),
                          child: const CircleAvatar(
                            radius: 44,
                            backgroundColor: _inputSurface,
                            child: Icon(Icons.person,
                                size: 46, color: _glowGold),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _fullName ?? 'GeoJeep Commuter',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _userEmail ?? '',
                          style: const TextStyle(
                              fontSize: 14, color: Colors.white60),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.greenAccent),
                          ),
                          child: Text(
                            'COMMUTER • ${_accountStatus.toUpperCase()}',
                            style: const TextStyle(
                              color: Colors.greenAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 3-Column Ride Analytics Summary
                  Row(
                    children: [
                      _buildStatCard('Trips', '$_totalTrips'),
                      const SizedBox(width: 10),
                      _buildStatCard(
                          'Distance', '${_totalDistanceKm.toStringAsFixed(1)} km'),
                      const SizedBox(width: 10),
                      _buildStatCard(
                          'Fare Paid', '₱${_totalFareSpent.toStringAsFixed(0)}'),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Menu Actions Card
                  Container(
                    decoration: BoxDecoration(
                      color: _cardSurface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _accentAmber.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      children: [
                        ListTile(
                          leading:
                              const Icon(Icons.edit_outlined, color: _glowGold),
                          title: const Text('Edit Profile Name',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600)),
                          trailing: const Icon(Icons.arrow_forward_ios,
                              size: 15, color: Colors.white38),
                          onTap: _showEditProfileSheet,
                        ),
                        Divider(
                            height: 1,
                            color: Colors.white.withValues(alpha: 0.08)),
                        ListTile(
                          leading: const Icon(Icons.history, color: _glowGold),
                          title: const Text('Ride History',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${_tripHistory.length} recorded trip${_tripHistory.length == 1 ? '' : 's'}',
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12),
                          ),
                          trailing: const Icon(Icons.arrow_forward_ios,
                              size: 15, color: Colors.white38),
                          onTap: _showRideHistorySheet,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Sign Out Pill Button
                  SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        side: const BorderSide(color: Colors.redAccent),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      icon: const Icon(Icons.logout),
                      label: const Text(
                        'LOG OUT',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, letterSpacing: 1.0),
                      ),
                      onPressed: _handleLogout,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildStatCard(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
        decoration: BoxDecoration(
          color: _cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _accentAmber.withValues(alpha: 0.4),
          ),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                color: _glowGold,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}