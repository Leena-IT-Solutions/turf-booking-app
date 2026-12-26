import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/turf.dart';
import 'api_client.dart';

class DeepLinkService {
  static const String pendingQrKey = 'pending_turf_qr_code';
  static const String firstLaunchCheckedKey = 'qr_first_launch_checked';

  static final AppLinks _appLinks = AppLinks();
  static StreamSubscription<Uri>? _sub;

  /// Extract an 8-character (or numeric) turf QR code from:
  /// - https://turf.infoleena.com/t/AB12CD34
  /// - turfbooking://turf/AB12CD34
  /// - Play Install Referrer string: utm_source=qr&turf_code=AB12CD34
  /// - Clipboard deferred token: TURFBOOKING:AB12CD34
  static String? extractTurfCodeFromUri(Uri? uri) {
    if (uri == null) return null;

    // 1. Custom scheme: turfbooking://turf/AB12CD34
    if (uri.scheme.toLowerCase() == 'turfbooking') {
      if (uri.host.toLowerCase() == 'turf' && uri.pathSegments.isNotEmpty) {
        return _cleanCode(uri.pathSegments.first);
      }
      if (uri.host.isNotEmpty && uri.host.toLowerCase() != 'turf') {
        return _cleanCode(uri.host);
      }
    }

    // 2. HTTPS App Link / Universal Link: /t/{code}
    final segments = uri.pathSegments;
    if (segments.length >= 2 && segments[0].toLowerCase() == 't') {
      return _cleanCode(segments[1]);
    }

    // 3. Query param fallback: ?turf_code=AB12CD34
    if (uri.queryParameters.containsKey('turf_code')) {
      return _cleanCode(uri.queryParameters['turf_code']);
    }

    return null;
  }

  /// Extract a turf code from a Play Store referrer or clipboard string.
  static String? extractTurfCodeFromRawString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();

    // Clipboard format: TURFBOOKING:AB12CD34
    final clipMatch = RegExp(r'^TURFBOOKING:([A-Za-z0-9]{4,16})$', caseSensitive: false).firstMatch(trimmed);
    if (clipMatch != null) {
      return _cleanCode(clipMatch.group(1));
    }

    // Referrer query string: utm_source=qr&turf_code=AB12CD34
    try {
      final params = Uri.splitQueryString(trimmed);
      if (params.containsKey('turf_code')) {
        return _cleanCode(params['turf_code']);
      }
    } catch (_) {}

    // Full URL inside string
    final uri = Uri.tryParse(trimmed);
    if (uri != null) {
      return extractTurfCodeFromUri(uri);
    }

    return null;
  }

  static String? _cleanCode(String? value) {
    if (value == null) return null;
    final cleaned = value.trim().toUpperCase();
    if (RegExp(r'^[A-Z0-9]{4,16}$').hasMatch(cleaned)) {
      return cleaned;
    }
    return null;
  }

  /// Extract a web-to-app partner auto-login handover code from:
  /// - turfbooking://onboard?handover=ABCDEF...
  /// - https://turf.infoleena.com/partner/download-app?handover=ABCDEF...
  /// - Clipboard token: TURFBOOKING_AUTH:ABCDEF...
  static String? extractHandoverCodeFromUri(Uri? uri) {
    if (uri == null) return null;
    final code = uri.queryParameters['handover'];
    if (code != null && RegExp(r'^[A-Za-z0-9]{12,64}$').hasMatch(code.trim())) {
      return code.trim();
    }
    if (uri.scheme.toLowerCase() == 'turfbooking' &&
        uri.host.toLowerCase() == 'auth' &&
        uri.pathSegments.isNotEmpty) {
      final seg = uri.pathSegments.first.trim();
      if (RegExp(r'^[A-Za-z0-9]{12,64}$').hasMatch(seg)) {
        return seg;
      }
    }
    return null;
  }

  static bool isPartnerOnboardUri(Uri? uri) {
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() == 'turfbooking' && uri.host.toLowerCase() == 'onboard') {
      return true;
    }
    return uri.pathSegments.any((s) => s.toLowerCase() == 'onboard-turf');
  }

  static String? extractHandoverCodeFromRawString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final m = RegExp(r'^TURFBOOKING_AUTH:([A-Za-z0-9]{12,64})$', caseSensitive: false).firstMatch(raw.trim());
    return m?.group(1);
  }

  static Future<Map<String, dynamic>?> exchangeHandoverCode(String code) async {
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/auth/exchange-handover'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({'code': code}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['access_token'] != null) {
          return data;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Start listening to incoming App Links / Universal Links and check first-launch deferred tokens.
  static Future<void> initialize({
    required Future<void> Function(String code) onTurfCodeDetected,
    Future<void> Function(Map<String, dynamic> authPayload)? onAuthHandoverDetected,
    VoidCallback? onOpenOnboardingDetected,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    Future<bool> handleIncomingUri(Uri? uri) async {
      if (uri == null) return false;
      final handover = extractHandoverCodeFromUri(uri);
      if (handover != null && onAuthHandoverDetected != null) {
        final payload = await exchangeHandoverCode(handover);
        if (payload != null) {
          await onAuthHandoverDetected(payload);
          return true;
        }
      }
      if (isPartnerOnboardUri(uri) && onOpenOnboardingDetected != null) {
        onOpenOnboardingDetected();
        return true;
      }
      final code = extractTurfCodeFromUri(uri);
      if (code != null) {
        await prefs.setString(pendingQrKey, code);
        await onTurfCodeDetected(code);
        return true;
      }
      return false;
    }

    // 1. Check initial deep link on cold start
    try {
      final initialUri = await _appLinks.getInitialLink();
      await handleIncomingUri(initialUri);
    } catch (_) {}

    // 2. Listen for deep links while the app is open in background/foreground
    _sub?.cancel();
    _sub = _appLinks.uriLinkStream.listen((Uri uri) async {
      await handleIncomingUri(uri);
    }, onError: (_) {});

    // 3. First-launch deferred deep-link check (clipboard token from /partner/download-app or /t/{code})
    final alreadyCheckedFirstLaunch = prefs.getBool(firstLaunchCheckedKey) ?? false;
    if (!alreadyCheckedFirstLaunch) {
      await prefs.setBool(firstLaunchCheckedKey, true);
      if (!kIsWeb && prefs.getString(pendingQrKey) == null) {
        try {
          final clipData = await Clipboard.getData(Clipboard.kTextPlain);
          final rawClip = clipData?.text;
          final handoverCode = extractHandoverCodeFromRawString(rawClip);
          if (handoverCode != null && onAuthHandoverDetected != null) {
            await Clipboard.setData(const ClipboardData(text: ''));
            final payload = await exchangeHandoverCode(handoverCode);
            if (payload != null) {
              await onAuthHandoverDetected(payload);
              return;
            }
          }
          final clipCode = extractTurfCodeFromRawString(rawClip);
          if (clipCode != null) {
            await prefs.setString(pendingQrKey, clipCode);
            await Clipboard.setData(const ClipboardData(text: ''));
            await onTurfCodeDetected(clipCode);
          }
        } catch (_) {}
      }
    } else {
      // If there's already a stored pending QR code from earlier in this session
      final stored = prefs.getString(pendingQrKey);
      if (stored != null && stored.isNotEmpty) {
        await onTurfCodeDetected(stored);
      }
    }
  }

  static Future<String?> getPendingTurfCode() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString(pendingQrKey);
    return (code != null && code.isNotEmpty) ? code : null;
  }

  static Future<void> clearPendingTurfCode() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(pendingQrKey);
  }

  /// Fetch Turf details by its 8-character QR code from GET /api/turfs/by-code/{code}.
  static Future<Turf?> fetchTurfByCode(String code, {String? token}) async {
    try {
      final headers = <String, String>{
        'Accept': 'application/json',
        if (token != null && token.isNotEmpty) ...ApiClient.authHeaders(token),
      };
      final response = await ApiClient.get(
        Uri.parse('${ApiClient.baseUrl}/turfs/by-code/$code'),
        headers: headers,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          return Turf.fromJson(data);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Report QR conversion attribution once the user registers or logs in.
  static Future<void> reportAttribution(String code, String token) async {
    try {
      final platform = defaultTargetPlatform == TargetPlatform.iOS
          ? 'ios'
          : (defaultTargetPlatform == TargetPlatform.android ? 'android' : 'desktop');
      await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/qr/attribution'),
        headers: ApiClient.authHeaders(token),
        body: jsonEncode({
          'code': code,
          'platform': platform,
        }),
      );
    } catch (_) {}
  }

  static void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}
