import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TermsPrivacyScreen extends StatefulWidget {
  final bool requireAcceptance;
  final VoidCallback? onAccepted;
  final int initialTabIndex; // 0 = Terms, 1 = Privacy, 2 = Data & Compliance

  const TermsPrivacyScreen({
    super.key,
    this.requireAcceptance = false,
    this.onAccepted,
    this.initialTabIndex = 0,
  });

  @override
  State<TermsPrivacyScreen> createState() => _TermsPrivacyScreenState();
}

class _TermsPrivacyScreenState extends State<TermsPrivacyScreen> {
  // GeoJeep Uniform Dark Obsidian & Amber Palette
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _inputSurface = Color(0xFF222834);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);
  static const Color _accentMint = Color(0xFF34D399);

  late int _selectedTab;
  bool _agreedToTerms = false;
  bool _agreedToPrivacy = false;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTabIndex.clamp(0, 2);
  }

  bool get _canProceed => _agreedToTerms && _agreedToPrivacy;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _bgObsidian,
        appBar: AppBar(
          backgroundColor: _cardSurface,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded,
                color: _glowGold, size: 20),
            onPressed: () => Navigator.of(context).pop(false),
          ),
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
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: _inputSurface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _glowGold.withValues(alpha: 0.8),
                    width: 1.3,
                  ),
                ),
                child: const Icon(
                  Icons.verified_user_rounded,
                  color: _glowGold,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Terms, Privacy & Compliance',
                  style: TextStyle(
                    color: _textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            // 3-TAB SEGMENTED BAR
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.55),
                    width: 1.3,
                  ),
                ),
                child: Row(
                  children: [
                    _buildTabButton(0, 'Terms'),
                    _buildTabButton(1, 'Privacy Policy'),
                    _buildTabButton(2, 'Data & Compliance'),
                  ],
                ),
              ),
            ),

            // TAB CONTENT
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (_selectedTab == 0) ..._buildTermsContent(),
                  if (_selectedTab == 1) ..._buildPrivacyContent(),
                  if (_selectedTab == 2) ..._buildDataComplianceContent(),
                ],
              ),
            ),

            if (widget.requireAcceptance) _buildAcceptanceFooter(context),
          ],
        ),
      ),
    );
  }

  Widget _buildTabButton(int index, String label) {
    final bool active = _selectedTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: active ? _accentAmber : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: active ? Colors.white : _textSecondary,
                fontSize: 13,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // TAB 0: TERMS & CONDITIONS
  // ============================================================
  List<Widget> _buildTermsContent() {
    return [
      _buildSectionTitle(
        icon: Icons.description_rounded,
        title: 'TERMS AND CONDITIONS OF USE',
        accentColor: _glowGold,
      ),
      const SizedBox(height: 12),
      _buildPolicyCard(
        number: '01',
        title: 'Acceptance & Platform Scope',
        body:
            'By using GeoJeep, you agree to these Terms and Conditions. GeoJeep provides real-time Public Utility Jeepney (PUJ) GPS location monitoring, IoT passenger seat-load estimation, and fleet management tools for Tagaytay City and Cavite corridors.',
      ),
      _buildPolicyCard(
        number: '02',
        title: 'User Roles & Responsibilities',
        bullets: const [
          'Commuters: View live jeepney locations, route polylines, and seat availability for personal travel planning.',
          'Drivers: Maintain accurate On-Duty/Off-Duty status, follow designated franchise routes, and avoid operating the phone while driving.',
          'Operators & Admins: Submit authentic LTFRB/LGU franchise permits and IDs, and verify authorized fleet drivers.',
        ],
      ),
      _buildPolicyCard(
        number: '03',
        title: 'GPS & IoT Sensor Accuracy Disclaimer',
        body:
            'Coordinates, speed (km/h), and passenger counts (from mobile GPS and ESP32 + VL53L1X sensors) are provided on an "as-is" basis. Signal drops or sensor obstruction may temporarily affect displayed estimates.',
      ),
    ];
  }

  // ============================================================
  // TAB 1: PRIVACY POLICY (RA 10173)
  // ============================================================
  List<Widget> _buildPrivacyContent() {
    return [
      _buildSectionTitle(
        icon: Icons.privacy_tip_rounded,
        title: 'PRIVACY POLICY (RA 10173)',
        accentColor: _accentMint,
      ),
      const SizedBox(height: 12),
      _buildPolicyCard(
        number: '01',
        title: 'Data Privacy Act of 2012 Compliance',
        accentColor: _accentMint,
        body:
            'GeoJeep processes personal data in compliance with Republic Act No. 10173 (Data Privacy Act of 2012), its IRR, and National Privacy Commission (NPC) guidelines under the principles of transparency, legitimate purpose, and proportionality.',
      ),
      _buildPolicyCard(
        number: '02',
        title: 'Categories of Personal Data Collected',
        accentColor: _accentMint,
        bullets: const [
          'Account Profile: Full name, email address, user role, and encrypted login credentials.',
          'Verification Credentials: Driver license number, vehicle plate number, business/cooperative name, and uploaded franchise/ID images.',
          'Fleet Telemetry: Real-time GPS coordinates, speed, route code, and anonymized passenger count deltas while a driver is On Duty.',
          'Commuter Location: Foreground GPS used only to center the map and estimate nearby jeepney distance; never sold or shared with advertisers.',
        ],
      ),
      _buildPolicyCard(
        number: '03',
        title: 'Data Sharing & Third-Party Processors',
        accentColor: _accentMint,
        body:
            'GeoJeep never sells personal data. Cloud database storage and authentication run on Supabase (with TLS encryption and Row-Level Security), while map tiles and routing use OpenStreetMap and OpenRouteService.',
      ),
    ];
  }

  // ============================================================
  // TAB 2: DATA & COMPLIANCE
  // ============================================================
  List<Widget> _buildDataComplianceContent() {
    return [
      _buildSectionTitle(
        icon: Icons.policy_rounded,
        title: 'DATA GOVERNANCE & REGULATORY COMPLIANCE',
        accentColor: _accentMint,
      ),
      const SizedBox(height: 12),
      _buildPolicyCard(
        number: '01',
        title: 'Regulatory & Transit Standards',
        accentColor: _accentMint,
        bullets: const [
          'Philippine Data Privacy Act (RA 10173): Lawful processing, explicit user consent, and strict role-based access control.',
          'LTFRB & LGU Transit Alignment: Route codes, franchise verification, and 60 km/h road safety overspeed monitoring.',
          'Google Play User Data Policy: Prominent disclosure of foreground/background location usage solely for active transit tracking.',
        ],
      ),
      _buildPolicyCard(
        number: '02',
        title: 'Data Retention & Security Controls',
        accentColor: _accentMint,
        bullets: const [
          'Live GPS Coordinates: Overwritten in real time during active shifts; stops immediately when the driver switches to Off Duty.',
          'Verification Documents: Stored in restricted Supabase Storage buckets accessible only to verified Administrators.',
          'Account Records: Retained while the account is active and permanently purged within 30 days of an approved erasure request.',
        ],
      ),
      _buildPolicyCard(
        number: '03',
        title: 'Data Protection Officer (DPO) Contact',
        accentColor: _glowGold,
        body:
            'For privacy inquiries, data rectification, or account erasure requests under RA 10173, contact the GeoJeep Development & Data Compliance Team at privacy@geojeeps.ph or through the City College of Tagaytay BSIT Capstone Project Office.',
      ),
    ];
  }

  Widget _buildSectionTitle({
    required IconData icon,
    required String title,
    required Color accentColor,
  }) {
    return Row(
      children: [
        Container(
          width: 4.5,
          height: 20,
          decoration: BoxDecoration(
            color: accentColor,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 9),
        Icon(icon, color: accentColor, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: accentColor,
              fontSize: 14,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPolicyCard({
    required String number,
    required String title,
    String? body,
    List<String>? bullets,
    Color accentColor = _glowGold,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: accentColor.withValues(alpha: 0.6),
                  ),
                ),
                child: Text(
                  number,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (body != null)
            Text(
              body,
              style: TextStyle(
                color: _textSecondary.withValues(alpha: 0.9),
                fontSize: 13.8,
                height: 1.48,
              ),
            ),
          if (bullets != null)
            ...bullets.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: accentColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item,
                        style: TextStyle(
                          color: _textSecondary.withValues(alpha: 0.9),
                          fontSize: 13.8,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAcceptanceFooter(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      decoration: BoxDecoration(
        color: _cardSurface,
        border: Border(
          top: BorderSide(
            color: _accentAmber.withValues(alpha: 0.65),
            width: 1.5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildConsentCheckbox(
              value: _agreedToTerms,
              label: 'I agree to the GeoJeep Terms & Conditions.',
              onChanged: (val) => setState(() => _agreedToTerms = val ?? false),
            ),
            const SizedBox(height: 6),
            _buildConsentCheckbox(
              value: _agreedToPrivacy,
              label:
                  'I acknowledge the Privacy Policy & Data Compliance notice under RA 10173.',
              onChanged: (val) =>
                  setState(() => _agreedToPrivacy = val ?? false),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      _canProceed ? _accentAmber : _inputSurface,
                  foregroundColor: Colors.white,
                  disabledForegroundColor: Colors.white38,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: _canProceed ? _glowGold : Colors.white12,
                      width: 1.4,
                    ),
                  ),
                ),
                icon: const Icon(Icons.check_circle_rounded, size: 20),
                label: const Text(
                  'I AGREE & CONTINUE',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
                onPressed: _canProceed
                    ? () {
                        widget.onAccepted?.call();
                        Navigator.of(context).pop(true);
                      }
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConsentCheckbox({
    required bool value,
    required String label,
    required ValueChanged<bool?> onChanged,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => onChanged(!value),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: value,
              activeColor: _accentAmber,
              checkColor: Colors.white,
              side: BorderSide(
                color: value ? _glowGold : Colors.white54,
                width: 1.5,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
              onChanged: onChanged,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: _textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}