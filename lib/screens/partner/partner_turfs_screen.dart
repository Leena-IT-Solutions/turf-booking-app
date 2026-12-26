import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/snackbar_helper.dart';
import 'turf_onboarding_screen.dart';

class PartnerTurfsScreen extends StatefulWidget {
  final String token;
  final bool autoOpenWizardIfEmpty;
  final void Function(Map<String, dynamic> partnerSummary, List<String> manageableTurfIds)? onPartnerSummaryUpdated;

  const PartnerTurfsScreen({
    super.key,
    required this.token,
    this.autoOpenWizardIfEmpty = false,
    this.onPartnerSummaryUpdated,
  });

  @override
  State<PartnerTurfsScreen> createState() => _PartnerTurfsScreenState();
}

class _PartnerTurfsScreenState extends State<PartnerTurfsScreen> {
  bool _loading = true;
  bool _autoOpenedOnce = false;
  Map<String, dynamic>? _catalogData;
  List<Map<String, dynamic>> _turfs = [];
  Map<String, dynamic>? _partnerSummary;

  @override
  void initState() {
    super.initState();
    _loadPartnerCatalog();
  }

  void _showError(String msg) => SnackbarHelper.showError(context, msg);
  void _showSuccess(String msg) => SnackbarHelper.showSuccess(context, msg);

  Future<void> _loadPartnerCatalog() async {
    if (mounted) setState(() => _loading = true);
    try {
      final response = await ApiClient.get(
        Uri.parse('${ApiClient.baseUrl}/partner/onboarding/catalog'),
        headers: ApiClient.authHeaders(widget.token),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && mounted) {
          final turfs = data['turfs'] is List
              ? List<Map<String, dynamic>>.from(
                  (data['turfs'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
                )
              : <Map<String, dynamic>>[];
          final summary = data['partner_summary'] is Map
              ? Map<String, dynamic>.from(data['partner_summary'] as Map)
              : null;

          setState(() {
            _catalogData = data;
            _turfs = turfs;
            _partnerSummary = summary;
            _loading = false;
          });

          if (summary != null) {
            final ids = turfs.map((t) => t['id'].toString()).toList();
            widget.onPartnerSummaryUpdated?.call(summary, ids);
          }

          if (widget.autoOpenWizardIfEmpty && !_autoOpenedOnce && turfs.isEmpty) {
            _autoOpenedOnce = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _openWizard(null);
            });
          }
        }
      } else {
        if (mounted) {
          setState(() => _loading = false);
          _showError('Could not load your partner turfs.');
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        _showError('Network error while loading partner turfs.');
      }
    }
  }

  Future<void> _openWizard(Map<String, dynamic>? turf) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TurfOnboardingScreen(
          token: widget.token,
          initialTurf: turf,
          catalogData: _catalogData,
          onSaved: (updatedTurf, summary) {
            if (summary != null && mounted) {
              setState(() => _partnerSummary = summary);
            }
          },
        ),
      ),
    );
    if (mounted) {
      await _loadPartnerCatalog();
    }
  }

  Future<void> _toggleBooking(Map<String, dynamic> turf) async {
    final id = turf['id'];
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/$id/toggle-booking'),
        headers: ApiClient.authHeaders(widget.token),
      );
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        _showSuccess(data['message']?.toString() ?? 'Updated booking status.');
        await _loadPartnerCatalog();
      } else {
        _showError(data['message']?.toString() ?? 'Failed to toggle booking status.');
      }
    } catch (_) {
      _showError('Network error while updating booking status.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _loadPartnerCatalog,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (_partnerSummary?['on_trial'] == true) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.workspace_premium_rounded, color: Color(0xFF10B981), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '30-Day Free Trial Active (${_partnerSummary?['trial_days_left'] ?? 30} days left) · 0% Platform Commission',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          if (_turfs.isEmpty)
            _buildEmptyOnboardingHero(theme, isDark)
          else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Your Venues (${_turfs.length})',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                ElevatedButton.icon(
                  onPressed: () => _openWizard(null),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(
                    'Add Turf',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ..._turfs.map((turf) => _buildTurfCard(turf, theme, isDark)),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyOnboardingHero(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF065F46), Color(0xFF10B981)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF10B981).withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'PARTNER ONBOARDING · 2 MINUTES',
              style: TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Onboard Your Sports Turf & Go Live Today',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Pin your turf with phone GPS, upload pitch photos directly from your gallery/camera, and set hourly slot pricing in 5 simple steps.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          _buildHeroBullet('1-Tap Phone GPS & Interactive Map Pin'),
          _buildHeroBullet('Direct Camera & Gallery Photo Upload'),
          _buildHeroBullet('Weekday & Weekend Hourly ₹ Slot Pricing'),
          _buildHeroBullet('Instant Shareable QR Booking Link'),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _openWizard(null),
              icon: const Icon(Icons.rocket_launch_rounded, size: 20),
              label: const Text(
                'Start Turf Onboarding Now',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF065F46),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroBullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: Colors.white, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTurfCard(Map<String, dynamic> turf, ThemeData theme, bool isDark) {
    final status = (turf['status'] ?? 'Draft').toString();
    final progress = turf['progress'] is Map ? Map<String, dynamic>.from(turf['progress'] as Map) : <String, dynamic>{};
    final pct = (progress['percentage'] is num) ? (progress['percentage'] as num).toInt() : 0;
    final requiredDone = progress['required_completed'] == true;
    final photos = turf['photos'] is List ? (turf['photos'] as List) : const [];
    final coverUrl = photos.isNotEmpty && photos.first is Map
        ? ApiClient.formatImageUrl((photos.first as Map)['url']?.toString())
        : '';
    final loc = turf['location'] is Map ? Map<String, dynamic>.from(turf['location'] as Map) : <String, dynamic>{};
    final qrUrl = (turf['qr_url'] ?? '').toString();
    final isBookingOpen = turf['is_booking_open'] != false;

    Color statusColor = Colors.orange;
    String statusLabel = status;
    if (status == 'Approved') {
      statusColor = const Color(0xFF10B981);
      statusLabel = 'Live · Approved';
    } else if (status == 'Pending') {
      statusColor = Colors.blue;
      statusLabel = 'Under Verification';
    } else if (status == 'Rejected') {
      statusColor = Colors.red;
      statusLabel = 'Action Required';
    } else {
      statusLabel = 'Draft · Setup Incomplete';
    }

    final needsAction = status == 'Draft' || status == 'Rejected' || !requiredDone;

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: needsAction
              ? Colors.orange.withValues(alpha: 0.45)
              : Colors.grey.withValues(alpha: 0.22),
          width: needsAction ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 68,
                    height: 68,
                    child: coverUrl.isNotEmpty
                        ? Image.network(
                            coverUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Container(
                              color: theme.colorScheme.primary.withValues(alpha: 0.12),
                              child: Icon(Icons.stadium_rounded, color: theme.colorScheme.primary),
                            ),
                          )
                        : Container(
                            color: theme.colorScheme.primary.withValues(alpha: 0.12),
                            child: Icon(Icons.stadium_rounded, color: theme.colorScheme.primary, size: 30),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        (turf['name'] ?? 'Untitled Turf').toString(),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (loc['address'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Progress bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Onboarding Completeness',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600], fontWeight: FontWeight.w600),
                ),
                Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: pct >= 80 ? const Color(0xFF10B981) : Colors.orange[800],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (pct / 100.0).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: isDark ? Colors.grey[800] : Colors.grey[200],
                valueColor: AlwaysStoppedAnimation<Color>(
                  pct >= 80 ? const Color(0xFF10B981) : Colors.orange,
                ),
              ),
            ),

            if (qrUrl.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark ? Colors.black26 : Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.qr_code_2_rounded, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        qrUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Copy Booking Link',
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: qrUrl));
                        _showSuccess('QR Booking Link copied!');
                      },
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Open Booking Page',
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      onPressed: () async {
                        final uri = Uri.tryParse(qrUrl);
                        if (uri != null) {
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),
            Row(
              children: [
                if (status == 'Approved') ...[
                  Row(
                    children: [
                      Switch(
                        value: isBookingOpen,
                        onChanged: (_) => _toggleBooking(turf),
                      ),
                      Text(
                        isBookingOpen ? 'Bookings Open' : 'Paused',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
                Expanded(
                  flex: status == 'Approved' ? 0 : 1,
                  child: ElevatedButton.icon(
                    onPressed: () => _openWizard(turf),
                    icon: Icon(
                      needsAction ? Icons.play_arrow_rounded : Icons.edit_outlined,
                      size: 18,
                    ),
                    label: Text(
                      needsAction ? 'Continue Turf Setup' : 'Edit Turf & Pricing',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: needsAction ? Colors.orange[800] : theme.colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
