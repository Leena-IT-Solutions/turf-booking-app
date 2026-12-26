import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/notification_service.dart';
import '../../core/snackbar_helper.dart';
import '../map_picker_screen.dart';

class TurfOnboardingScreen extends StatefulWidget {
  final String token;
  final Map<String, dynamic>? initialTurf;
  final Map<String, dynamic>? catalogData;
  final void Function(Map<String, dynamic>? turf, Map<String, dynamic>? partnerSummary)? onSaved;

  const TurfOnboardingScreen({
    super.key,
    required this.token,
    this.initialTurf,
    this.catalogData,
    this.onSaved,
  });

  @override
  State<TurfOnboardingScreen> createState() => _TurfOnboardingScreenState();
}

class _TurfOnboardingScreenState extends State<TurfOnboardingScreen> {
  final ImagePicker _imagePicker = ImagePicker();

  bool _catalogLoading = false;
  bool _saving = false;
  bool _uploadingPhotos = false;
  bool _locatingGps = false;

  int _currentStep = 0; // 0..4

  // Catalog lists
  List<String> _surfaceTypes = const ['Synthetic', 'Mat', 'Natural', 'Indoor', 'Hard', 'Other'];
  List<Map<String, dynamic>> _sports = [];
  List<Map<String, dynamic>> _facilities = [];
  List<Map<String, dynamic>> _equipments = [];
  List<Map<String, String>> _states = [
    const {'code': '27', 'name': 'Maharashtra'},
  ];

  // Turf state
  int? _turfId;
  String _turfStatus = 'Draft';
  String? _qrUrl;

  // Step 1: Venue & GPS
  final TextEditingController _turfNameController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _pincodeController = TextEditingController();
  final TextEditingController _contactMobileController = TextEditingController();
  String _selectedStateCode = '27';
  double? _latitude;
  double? _longitude;

  // Step 2: Surface, Sports & Amenities
  String _selectedSurfaceType = 'Synthetic';
  final Set<int> _selectedSportIds = {};
  final Set<int> _selectedFacilityIds = {};
  final Set<int> _selectedEquipmentIds = {};
  final TextEditingController _areaController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();

  // Step 3: Photos
  List<Map<String, dynamic>> _photos = [];

  // Step 4: Operating Hours & Pricing
  String _openFrom = '06:00';
  String _openTo = '23:00';
  String _pricingMode = 'flat'; // 'flat' | 'weekday_weekend'
  final TextEditingController _weekdayRateController = TextEditingController(text: '1000');
  final TextEditingController _weekendRateController = TextEditingController(text: '1200');

  // Step 5: Payments, GST & Payout
  bool _isOnlinePaymentActive = true;
  bool _isPayAtLocationActive = true;
  bool _isBookingOpen = true;
  bool _isGstBillingActive = false;
  String _gstPricingType = 'included';
  final TextEditingController _gstNumberController = TextEditingController();

  String _payoutMethod = 'skip'; // 'skip' | 'upi' | 'bank'
  final TextEditingController _upiIdController = TextEditingController();
  final TextEditingController _bankAccountNameController = TextEditingController();
  final TextEditingController _bankAccountNumberController = TextEditingController();
  final TextEditingController _bankIfscController = TextEditingController();

  static const List<String> _stepTitles = [
    'Location',
    'Sports',
    'Photos',
    'Pricing',
    'Submit',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.catalogData != null) {
      _applyCatalog(widget.catalogData!);
    } else {
      _fetchCatalog();
    }
    if (widget.initialTurf != null) {
      _applyTurfPayload(widget.initialTurf!, jumpToIncompleteStep: true);
    }
  }

  @override
  void dispose() {
    _turfNameController.dispose();
    _addressController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _contactMobileController.dispose();
    _areaController.dispose();
    _descriptionController.dispose();
    _weekdayRateController.dispose();
    _weekendRateController.dispose();
    _gstNumberController.dispose();
    _upiIdController.dispose();
    _bankAccountNameController.dispose();
    _bankAccountNumberController.dispose();
    _bankIfscController.dispose();
    super.dispose();
  }

  void _showError(String msg) => SnackbarHelper.showError(context, msg);
  void _showSuccess(String msg) => SnackbarHelper.showSuccess(context, msg);

  Future<void> _fetchCatalog() async {
    setState(() => _catalogLoading = true);
    try {
      final response = await ApiClient.get(
        Uri.parse('${ApiClient.baseUrl}/partner/onboarding/catalog'),
        headers: ApiClient.authHeaders(widget.token),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && mounted) {
          setState(() {
            _applyCatalog(data);
            _catalogLoading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() => _catalogLoading = false);
          _showError('Failed to load onboarding options.');
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _catalogLoading = false);
        _showError('Network error while loading onboarding catalog.');
      }
    }
  }

  void _applyCatalog(Map<String, dynamic> data) {
    if (data['surface_types'] is List) {
      final list = List<String>.from((data['surface_types'] as List).map((e) => e.toString()));
      if (list.isNotEmpty) _surfaceTypes = list;
    }
    if (data['sports'] is List) {
      _sports = List<Map<String, dynamic>>.from(
        (data['sports'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      if (_turfId == null && _selectedSportIds.isEmpty && _sports.isNotEmpty) {
        // Pre-select Box Cricket / Cricket or first sport for instant convenience
        final defaultSport = _sports.firstWhere(
          (s) => s['name'].toString().toLowerCase().contains('cricket'),
          orElse: () => _sports.first,
        );
        if (defaultSport['id'] is int) {
          _selectedSportIds.add(defaultSport['id'] as int);
        }
      }
    }
    if (data['facilities'] is List) {
      _facilities = List<Map<String, dynamic>>.from(
        (data['facilities'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }
    if (data['equipments'] is List) {
      _equipments = List<Map<String, dynamic>>.from(
        (data['equipments'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }
    if (data['states'] is List) {
      final parsed = (data['states'] as List).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return {
          'code': (m['code'] ?? '27').toString(),
          'name': (m['name'] ?? 'Maharashtra').toString(),
        };
      }).toList();
      if (parsed.isNotEmpty) {
        _states = parsed;
      }
    }
    if (data['owner_payout'] is Map) {
      final payout = Map<String, dynamic>.from(data['owner_payout'] as Map);
      final upi = (payout['upi_id'] ?? '').toString();
      final accNo = (payout['bank_account_number'] ?? '').toString();
      final ifsc = (payout['bank_ifsc'] ?? '').toString();
      final accName = (payout['bank_account_name'] ?? '').toString();
      if (_upiIdController.text.isEmpty && upi.isNotEmpty) {
        _upiIdController.text = upi;
        _payoutMethod = 'upi';
      }
      if (_bankAccountNameController.text.isEmpty && accName.isNotEmpty) {
        _bankAccountNameController.text = accName;
      }
      if (_bankAccountNumberController.text.isEmpty && accNo.isNotEmpty) {
        _bankAccountNumberController.text = accNo;
        _bankIfscController.text = ifsc;
        if (upi.isEmpty) _payoutMethod = 'bank';
      }
    }
  }

  void _applyTurfPayload(Map<String, dynamic> turf, {bool jumpToIncompleteStep = false}) {
    _turfId = turf['id'] is int ? turf['id'] as int : int.tryParse('${turf['id']}');
    _turfStatus = (turf['status'] ?? 'Draft').toString();
    _qrUrl = turf['qr_url']?.toString();

    _turfNameController.text = (turf['name'] ?? '').toString();
    final surface = (turf['type'] ?? 'Synthetic').toString();
    if (_surfaceTypes.contains(surface)) {
      _selectedSurfaceType = surface;
    }
    _areaController.text = (turf['area'] ?? '').toString();
    _descriptionController.text = (turf['description'] ?? '').toString();

    _isOnlinePaymentActive = turf['is_online_payment_active'] != false;
    _isPayAtLocationActive = turf['is_pay_at_location_active'] != false;
    _isBookingOpen = turf['is_booking_open'] != false;

    if (turf['location'] is Map) {
      final loc = Map<String, dynamic>.from(turf['location'] as Map);
      _addressController.text = (loc['address'] ?? '').toString();
      _contactMobileController.text = (loc['contact_number'] ?? '').toString();
      if (loc['latitude'] != null) {
        _latitude = double.tryParse(loc['latitude'].toString());
      }
      if (loc['longitude'] != null) {
        _longitude = double.tryParse(loc['longitude'].toString());
      }
    }

    if (turf['taxation'] is Map) {
      final tax = Map<String, dynamic>.from(turf['taxation'] as Map);
      _cityController.text = (tax['city'] ?? '').toString();
      _pincodeController.text = (tax['pincode'] ?? '').toString();
      final sc = (tax['state_code'] ?? '27').toString().padLeft(2, '0');
      if (_states.any((s) => s['code'] == sc)) {
        _selectedStateCode = sc;
      }
      _isGstBillingActive = tax['is_gst_billing_active'] == true;
      _gstPricingType = (tax['gst_pricing_type'] ?? 'included').toString();
      _gstNumberController.text = (tax['gst_number'] ?? '').toString();
    }

    if (turf['sport_ids'] is List) {
      _selectedSportIds
        ..clear()
        ..addAll((turf['sport_ids'] as List).map((e) => int.tryParse('$e')).whereType<int>());
    }
    if (turf['facility_ids'] is List) {
      _selectedFacilityIds
        ..clear()
        ..addAll((turf['facility_ids'] as List).map((e) => int.tryParse('$e')).whereType<int>());
    }
    if (turf['equipment_ids'] is List) {
      _selectedEquipmentIds
        ..clear()
        ..addAll((turf['equipment_ids'] as List).map((e) => int.tryParse('$e')).whereType<int>());
    }

    if (turf['photos'] is List) {
      _photos = List<Map<String, dynamic>>.from(
        (turf['photos'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }

    if (turf['schedule_pricing'] is Map) {
      final sp = Map<String, dynamic>.from(turf['schedule_pricing'] as Map);
      if (sp['open_from'] != null && sp['open_from'].toString().isNotEmpty) {
        _openFrom = sp['open_from'].toString();
      }
      if (sp['open_to'] != null && sp['open_to'].toString().isNotEmpty) {
        _openTo = sp['open_to'].toString();
      }
      if (sp['pricing_mode'] == 'weekday_weekend') {
        _pricingMode = 'weekday_weekend';
      } else {
        _pricingMode = 'flat';
      }
      if (sp['weekday_rate'] != null) {
        final wr = (sp['weekday_rate'] as num).toDouble();
        _weekdayRateController.text = wr == wr.roundToDouble() ? wr.toInt().toString() : wr.toString();
      }
      if (sp['weekend_rate'] != null) {
        final wer = (sp['weekend_rate'] as num).toDouble();
        _weekendRateController.text = wer == wer.roundToDouble() ? wer.toInt().toString() : wer.toString();
      }
    }

    if (jumpToIncompleteStep && (_turfStatus == 'Draft' || _turfStatus == 'Rejected')) {
      final progress = turf['progress'];
      if (progress is Map) {
        final stepNum = progress['first_incomplete_step'];
        if (stepNum is int) {
          // Backend 12-step mapping -> 5 mobile steps
          if (stepNum <= 2) {
            _currentStep = 0;
          } else if (stepNum <= 5) {
            _currentStep = 1;
          } else if (stepNum == 6) {
            _currentStep = 2;
          } else if (stepNum <= 8) {
            _currentStep = 3;
          } else {
            _currentStep = 4;
          }
        }
      }
    }
  }

  Future<void> _useCurrentGps() async {
    setState(() => _locatingGps = true);
    try {
      final permission = await NotificationService.ensureLocationPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        if (mounted) {
          _showError('Location permission denied. You can also tap "Pick on Map".');
          setState(() => _locatingGps = false);
        }
        return;
      }

      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          _showError('Please turn on device Location / GPS or use "Pick on Map".');
          setState(() => _locatingGps = false);
        }
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }

      if (pos == null) {
        if (mounted) {
          _showError('Could not read GPS coordinates. Please use "Pick on Map".');
          setState(() => _locatingGps = false);
        }
        return;
      }

      await _updateCoordinatesAndReverseGeocode(pos.latitude, pos.longitude, overwriteEmptyOnly: false);
      if (mounted) {
        _showSuccess('GPS location pinned accurately!');
      }
    } catch (_) {
      if (mounted) {
        _showError('Failed to fetch current GPS location.');
      }
    } finally {
      if (mounted) {
        setState(() => _locatingGps = false);
      }
    }
  }

  Future<void> _openMapPicker() async {
    final result = await Navigator.push<LatLng>(
      context,
      MaterialPageRoute(
        builder: (_) => MapPickerScreen(
          initialLatitude: _latitude ?? 19.0760,
          initialLongitude: _longitude ?? 72.8777,
        ),
      ),
    );
    if (result != null && mounted) {
      await _updateCoordinatesAndReverseGeocode(
        result.latitude,
        result.longitude,
        overwriteEmptyOnly: _addressController.text.trim().isNotEmpty,
      );
      if (mounted) {
        _showSuccess('Map location pinned!');
      }
    }
  }

  Future<void> _updateCoordinatesAndReverseGeocode(
    double lat,
    double lng, {
    required bool overwriteEmptyOnly,
  }) async {
    setState(() {
      _latitude = lat;
      _longitude = lng;
    });

    try {
      final placemarks = await Geocoding().placemarkFromCoordinates(lat, lng);
      if (placemarks.isNotEmpty && mounted) {
        final p = placemarks.first;
        final parts = <String>[
          if ((p.name ?? '').trim().isNotEmpty) p.name!.trim(),
          if ((p.subLocality ?? '').trim().isNotEmpty) p.subLocality!.trim(),
          if ((p.street ?? '').trim().isNotEmpty && p.street!.trim() != p.name?.trim()) p.street!.trim(),
        ];
        final resolvedAddress = parts.toSet().join(', ');
        final resolvedCity = (p.locality ?? p.subAdministrativeArea ?? '').trim();
        final resolvedPin = (p.postalCode ?? '').trim();
        final resolvedAdmin = (p.administrativeArea ?? '').trim().toLowerCase();

        setState(() {
          if (resolvedAddress.isNotEmpty && (!overwriteEmptyOnly || _addressController.text.trim().isEmpty)) {
            _addressController.text = resolvedAddress;
          }
          if (resolvedCity.isNotEmpty && (!overwriteEmptyOnly || _cityController.text.trim().isEmpty)) {
            _cityController.text = resolvedCity;
          }
          if (resolvedPin.isNotEmpty && (!overwriteEmptyOnly || _pincodeController.text.trim().isEmpty)) {
            _pincodeController.text = resolvedPin;
          }
          if (resolvedAdmin.isNotEmpty) {
            for (final st in _states) {
              if ((st['name'] ?? '').toLowerCase() == resolvedAdmin) {
                _selectedStateCode = st['code']!;
                break;
              }
            }
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _validateStep1AndAdvance() async {
    if (_turfNameController.text.trim().isEmpty) {
      _showError('Please enter your Turf / Venue Name.');
      return;
    }
    if (_addressController.text.trim().isEmpty) {
      _showError('Please enter the street address or tap "Use Current GPS".');
      return;
    }

    if (_latitude == null || _longitude == null) {
      // Try auto-geocoding the entered address so the partner isn't blocked
      setState(() => _saving = true);
      try {
        final query = [
          _addressController.text.trim(),
          if (_cityController.text.trim().isNotEmpty) _cityController.text.trim(),
          'India',
        ].join(', ');
        final locations = await Geocoding().locationFromAddress(query);
        if (locations.isNotEmpty) {
          _latitude = locations.first.latitude;
          _longitude = locations.first.longitude;
        }
      } catch (_) {}
      if (mounted) setState(() => _saving = false);

      if (_latitude == null || _longitude == null) {
        _showError('Please tap "Use Current GPS" or "Pick on Map" to pin your turf location.');
        return;
      }
    }

    setState(() => _currentStep = 1);
  }

  Future<bool> _saveVenueStep() async {
    if (_selectedSportIds.isEmpty) {
      _showError('Please select at least one sport played at your turf.');
      return false;
    }

    setState(() => _saving = true);
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/save-step'),
        headers: ApiClient.authHeaders(widget.token),
        body: jsonEncode({
          'section': 'venue',
          if (_turfId != null) 'turf_id': _turfId,
          'turf_name': _turfNameController.text.trim(),
          'surface_type': _selectedSurfaceType,
          'area': _areaController.text.trim(),
          'description': _descriptionController.text.trim(),
          'address': _addressController.text.trim(),
          'city': _cityController.text.trim(),
          'pincode': _pincodeController.text.trim(),
          'state_code': _selectedStateCode,
          'latitude': _latitude,
          'longitude': _longitude,
          'contact_number': _contactMobileController.text.trim(),
          'sport_ids': _selectedSportIds.toList(),
          'facility_ids': _selectedFacilityIds.toList(),
          'equipment_ids': _selectedEquipmentIds.toList(),
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        return true;
      } else {
        _showError(_extractApiError(data, 'Could not save venue details.'));
        return false;
      }
    } catch (_) {
      _showError('Network error while saving venue details.');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickAndUploadPhotos({required bool fromCamera}) async {
    if (_turfId == null) {
      final ok = await _saveVenueStep();
      if (!ok || _turfId == null) return;
    }

    List<XFile> picked = [];
    try {
      if (fromCamera) {
        final photo = await _imagePicker.pickImage(
          source: ImageSource.camera,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 82,
        );
        if (photo != null) picked = [photo];
      } else {
        picked = await _imagePicker.pickMultiImage(
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 82,
        );
      }
    } catch (e) {
      _showError('Could not access camera or gallery. Check app permissions.');
      return;
    }

    if (picked.isEmpty) return;

    setState(() => _uploadingPhotos = true);
    try {
      final uri = Uri.parse('${ApiClient.baseUrl}/partner/turfs/$_turfId/photos');
      final request = http.MultipartRequest('POST', uri);
      request.headers['Accept'] = 'application/json';
      request.headers['Authorization'] = 'Bearer ${widget.token}';

      for (int i = 0; i < picked.length && i < 10; i++) {
        final xfile = picked[i];
        final bytes = await xfile.readAsBytes();
        final rawName = xfile.name.trim();
        final safeName = rawName.isNotEmpty ? rawName : 'turf_photo_${i + 1}.jpg';
        request.files.add(
          http.MultipartFile.fromBytes(
            'photos[]',
            bytes,
            filename: safeName,
          ),
        );
      }

      final streamed = await ApiClient.client.send(request);
      final response = ApiClient.checkResponse(await http.Response.fromStream(streamed));
      final data = jsonDecode(response.body);

      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null && mounted) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        _showSuccess(data['message']?.toString() ?? 'Photo(s) uploaded!');
      } else {
        _showError(_extractApiError(data, 'Photo upload failed.'));
      }
    } catch (_) {
      _showError('Network error while uploading photos.');
    } finally {
      if (mounted) setState(() => _uploadingPhotos = false);
    }
  }

  Future<void> _setCoverPhoto(int photoId) async {
    if (_turfId == null) return;
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/$_turfId/photos/$photoId/cover'),
        headers: ApiClient.authHeaders(widget.token),
      );
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        if (data['turf'] is Map && mounted) {
          setState(() => _applyTurfPayload(Map<String, dynamic>.from(data['turf'] as Map)));
        }
        _showSuccess('Cover photo updated.');
      }
    } catch (_) {}
  }

  Future<void> _deletePhoto(int photoId) async {
    if (_turfId == null) return;
    try {
      final response = await ApiClient.delete(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/$_turfId/photos/$photoId'),
        headers: ApiClient.authHeaders(widget.token),
      );
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null && mounted) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        _showSuccess('Photo removed.');
      }
    } catch (_) {
      _showError('Could not remove photo.');
    }
  }

  Future<bool> _saveSchedulePricingStep() async {
    if (_turfId == null) {
      final ok = await _saveVenueStep();
      if (!ok) return false;
    }

    final weekdayRate = double.tryParse(_weekdayRateController.text.trim());
    if (weekdayRate == null || weekdayRate < 50) {
      _showError('Please enter a valid hourly rate (minimum ₹50).');
      return false;
    }

    double weekendRate = weekdayRate;
    if (_pricingMode == 'weekday_weekend') {
      final parsedWeekend = double.tryParse(_weekendRateController.text.trim());
      if (parsedWeekend == null || parsedWeekend < 50) {
        _showError('Please enter a valid Sat–Sun weekend hourly rate (minimum ₹50).');
        return false;
      }
      weekendRate = parsedWeekend;
    }

    setState(() => _saving = true);
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/save-step'),
        headers: ApiClient.authHeaders(widget.token),
        body: jsonEncode({
          'section': 'schedule_pricing',
          'turf_id': _turfId,
          'open_from': _openFrom,
          'open_to': _openTo,
          'pricing_mode': _pricingMode,
          'weekday_rate': weekdayRate,
          'weekend_rate': weekendRate,
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null && mounted) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        return true;
      } else {
        _showError(_extractApiError(data, 'Could not save timings & pricing.'));
        return false;
      }
    } catch (_) {
      _showError('Network error while saving timings & pricing.');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _savePayoutRulesStep() async {
    if (_turfId == null) return false;

    setState(() => _saving = true);
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/save-step'),
        headers: ApiClient.authHeaders(widget.token),
        body: jsonEncode({
          'section': 'payout_rules',
          'turf_id': _turfId,
          'is_online_payment_active': _isOnlinePaymentActive,
          'is_pay_at_location_active': _isPayAtLocationActive,
          'is_booking_open': _isBookingOpen,
          'is_gst_billing_active': _isGstBillingActive,
          'gst_pricing_type': _gstPricingType,
          'gst_number': _gstNumberController.text.trim().toUpperCase(),
          'payout_method': _payoutMethod,
          'upi_id': _upiIdController.text.trim(),
          'bank_account_name': _bankAccountNameController.text.trim(),
          'bank_account_number': _bankAccountNumberController.text.trim(),
          'bank_ifsc': _bankIfscController.text.trim().toUpperCase(),
        }),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null && mounted) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        return true;
      } else {
        _showError(_extractApiError(data, 'Could not save payment settings.'));
        return false;
      }
    } catch (_) {
      _showError('Network error while saving payment settings.');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submitForVerification() async {
    if (_photos.isEmpty) {
      _showError('Please upload at least 1 photo of your turf in Step 3 before submitting.');
      setState(() => _currentStep = 2);
      return;
    }

    final savedRules = await _savePayoutRulesStep();
    if (!savedRules || _turfId == null) return;

    setState(() => _saving = true);
    try {
      final response = await ApiClient.post(
        Uri.parse('${ApiClient.baseUrl}/partner/turfs/$_turfId/submit'),
        headers: ApiClient.authHeaders(widget.token),
      );
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        final turf = data['turf'] is Map ? Map<String, dynamic>.from(data['turf'] as Map) : null;
        final summary = data['partner_summary'] is Map
            ? Map<String, dynamic>.from(data['partner_summary'] as Map)
            : null;
        if (turf != null && mounted) {
          setState(() => _applyTurfPayload(turf));
        }
        widget.onSaved?.call(turf, summary);
        if (mounted) {
          await _showSubmissionSuccessDialog(data['message']?.toString());
        }
      } else {
        _showError(_extractApiError(data, 'Please complete all required fields before submitting.'));
      }
    } catch (_) {
      _showError('Network error while submitting turf for verification.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showSubmissionSuccessDialog(String? message) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        return Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            24,
            24,
            24 + MediaQuery.of(sheetCtx).padding.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.verified_rounded,
                  size: 44,
                  color: Color(0xFF10B981),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _turfStatus == 'Approved'
                    ? 'Turf Updated Successfully!'
                    : 'Submitted for Verification!',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                message ??
                    'Our team has been notified and will verify your turf shortly. Your 30-day 0% commission free trial is active!',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[600], fontSize: 13.5),
              ),
              if (_qrUrl != null && _qrUrl!.isNotEmpty) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'YOUR DIRECT QR BOOKING LINK',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: Color(0xFF10B981),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _qrUrl!,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: _qrUrl!));
                                _showSuccess('Booking link copied!');
                              },
                              icon: const Icon(Icons.copy_rounded, size: 16),
                              label: const Text('Copy Link'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final uri = Uri.tryParse(_qrUrl!);
                                if (uri != null) {
                                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                                }
                              },
                              icon: const Icon(Icons.open_in_new_rounded, size: 16),
                              label: const Text('Preview'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    Navigator.pop(context, true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text(
                    'Done — Go to My Turfs',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _extractApiError(dynamic data, String fallback) {
    if (data is Map) {
      if (data['errors'] is Map) {
        final errs = data['errors'] as Map;
        if (errs.isNotEmpty) {
          final firstVal = errs.values.first;
          if (firstVal is List && firstVal.isNotEmpty) {
            return firstVal.first.toString();
          }
        }
      }
      if (data['message'] != null && data['message'].toString().trim().isNotEmpty) {
        return data['message'].toString();
      }
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _turfId == null ? 'Onboard Your Turf' : 'Setup: ${_turfNameController.text.isEmpty ? "Turf" : _turfNameController.text}',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
        ),
      ),
      body: _catalogLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                _buildStepHeader(theme, isDark),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    child: _buildCurrentStepContent(theme, isDark),
                  ),
                ),
                _buildBottomActionBar(theme, isDark),
              ],
            ),
    );
  }

  Widget _buildStepHeader(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2022) : Colors.white,
        border: Border(
          bottom: BorderSide(color: isDark ? Colors.white10 : Colors.grey.shade200),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: List.generate(_stepTitles.length, (idx) {
              final isActive = idx == _currentStep;
              final isDone = idx < _currentStep;
              final canTap = idx <= _currentStep || _turfId != null;

              return Expanded(
                child: InkWell(
                  onTap: canTap ? () => setState(() => _currentStep = idx) : null,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Column(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isActive
                                ? theme.colorScheme.primary
                                : (isDone
                                    ? theme.colorScheme.primary.withValues(alpha: 0.18)
                                    : (isDark ? Colors.grey[800] : Colors.grey[200])),
                          ),
                          alignment: Alignment.center,
                          child: isDone
                              ? Icon(Icons.check_rounded, size: 15, color: theme.colorScheme.primary)
                              : Text(
                                  '${idx + 1}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isActive
                                        ? Colors.white
                                        : (isDark ? Colors.grey[400] : Colors.grey[700]),
                                  ),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _stepTitles[idx],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                            color: isActive
                                ? theme.colorScheme.primary
                                : (isDark ? Colors.grey[400] : Colors.grey[600]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (_currentStep + 1) / _stepTitles.length,
              minHeight: 4,
              backgroundColor: isDark ? Colors.grey[800] : Colors.grey[200],
              valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentStepContent(ThemeData theme, bool isDark) {
    switch (_currentStep) {
      case 0:
        return _buildStep1Location(theme, isDark);
      case 1:
        return _buildStep2SportsAmenities(theme, isDark);
      case 2:
        return _buildStep3Photos(theme, isDark);
      case 3:
        return _buildStep4SchedulePricing(theme, isDark);
      case 4:
      default:
        return _buildStep5PayoutAndSubmit(theme, isDark);
    }
  }

  // --- STEP 1: VENUE & GPS LOCATION ---
  Widget _buildStep1Location(ThemeData theme, bool isDark) {
    final hasPin = _latitude != null && _longitude != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 1 · Venue & GPS Location',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Pin your turf on GPS so nearby players discover your venue first.',
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),

        // GPS Action Buttons
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _locatingGps ? null : _useCurrentGps,
                icon: _locatingGps
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Icon(Icons.my_location_rounded, size: 18),
                label: Text(
                  _locatingGps ? 'Locating...' : 'Use Current GPS',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _openMapPicker,
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text(
                  'Pick on Map',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: hasPin
                ? const Color(0xFF10B981).withValues(alpha: 0.1)
                : Colors.orange.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hasPin
                  ? const Color(0xFF10B981).withValues(alpha: 0.35)
                  : Colors.orange.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Icon(
                hasPin ? Icons.check_circle_rounded : Icons.location_searching_rounded,
                size: 17,
                color: hasPin ? const Color(0xFF10B981) : Colors.orange[800],
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasPin
                      ? 'GPS Pin Set (${_latitude!.toStringAsFixed(4)}, ${_longitude!.toStringAsFixed(4)})'
                      : 'Tap "Use Current GPS" if you are at the turf, or "Pick on Map".',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasPin
                        ? const Color(0xFF047857)
                        : (isDark ? Colors.orange[200] : Colors.orange[900]),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        TextField(
          controller: _turfNameController,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Turf / Venue Name *',
            hintText: 'e.g. Champions Box Cricket & Football Arena',
            prefixIcon: Icon(Icons.stadium_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
        const SizedBox(height: 14),

        TextField(
          controller: _addressController,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Street Address / Landmark *',
            hintText: 'Plot / Road / Area / Near Landmark',
            prefixIcon: Icon(Icons.place_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
        const SizedBox(height: 14),

        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _cityController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'City',
                  hintText: 'e.g. Mumbai',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _pincodeController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  counterText: '',
                  labelText: 'Pincode',
                  hintText: '400001',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        DropdownButtonFormField<String>(
          initialValue: _states.any((s) => s['code'] == _selectedStateCode)
              ? _selectedStateCode
              : _states.first['code'],
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'State *',
            prefixIcon: Icon(Icons.flag_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
          items: _states
              .map(
                (st) => DropdownMenuItem<String>(
                  value: st['code'],
                  child: Text(st['name'] ?? '', overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) setState(() => _selectedStateCode = val);
          },
        ),
        const SizedBox(height: 14),

        TextField(
          controller: _contactMobileController,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Venue Contact Number (For Players)',
            hintText: '10-digit mobile number',
            prefixIcon: Icon(Icons.phone_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
      ],
    );
  }

  // --- STEP 2: SURFACE, SPORTS & AMENITIES ---
  Widget _buildStep2SportsAmenities(ThemeData theme, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 2 · Turf Surface, Sports & Amenities',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Select your surface type and the sports players can book.',
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),

        const Text(
          'Surface Type *',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _surfaceTypes.map((surface) {
            final selected = _selectedSurfaceType == surface;
            return ChoiceChip(
              label: Text(surface),
              selected: selected,
              selectedColor: theme.colorScheme.primary.withValues(alpha: 0.2),
              labelStyle: TextStyle(
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                color: selected ? theme.colorScheme.primary : null,
              ),
              onSelected: (_) => setState(() => _selectedSurfaceType = surface),
            );
          }).toList(),
        ),
        const SizedBox(height: 18),

        const Text(
          'Sports Played Here * (Select 1 or more)',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        if (_sports.isEmpty)
          const Text('Loading sports...', style: TextStyle(color: Colors.grey))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _sports.map((sport) {
              final id = sport['id'] as int;
              final selected = _selectedSportIds.contains(id);
              return FilterChip(
                label: Text(sport['name']?.toString() ?? ''),
                selected: selected,
                selectedColor: theme.colorScheme.primary.withValues(alpha: 0.2),
                checkmarkColor: theme.colorScheme.primary,
                labelStyle: TextStyle(
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color: selected ? theme.colorScheme.primary : null,
                ),
                onSelected: (val) {
                  setState(() {
                    if (val) {
                      _selectedSportIds.add(id);
                    } else {
                      _selectedSportIds.remove(id);
                    }
                  });
                },
              );
            }).toList(),
          ),
        const SizedBox(height: 18),

        TextField(
          controller: _areaController,
          decoration: const InputDecoration(
            labelText: 'Ground Dimensions / Size (Optional)',
            hintText: 'e.g. 100 x 60 ft · 7v7 Box',
            prefixIcon: Icon(Icons.straighten_rounded),
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
        const SizedBox(height: 18),

        if (_facilities.isNotEmpty) ...[
          const Text(
            'Facilities Available (Optional)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _facilities.map((fac) {
              final id = fac['id'] as int;
              final selected = _selectedFacilityIds.contains(id);
              return FilterChip(
                label: Text(fac['name']?.toString() ?? ''),
                selected: selected,
                selectedColor: theme.colorScheme.primary.withValues(alpha: 0.16),
                checkmarkColor: theme.colorScheme.primary,
                onSelected: (val) {
                  setState(() {
                    if (val) {
                      _selectedFacilityIds.add(id);
                    } else {
                      _selectedFacilityIds.remove(id);
                    }
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
        ],

        if (_equipments.isNotEmpty) ...[
          const Text(
            'Free Equipment Provided (Optional)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _equipments.map((eq) {
              final id = eq['id'] as int;
              final selected = _selectedEquipmentIds.contains(id);
              return FilterChip(
                label: Text(eq['name']?.toString() ?? ''),
                selected: selected,
                selectedColor: theme.colorScheme.primary.withValues(alpha: 0.16),
                checkmarkColor: theme.colorScheme.primary,
                onSelected: (val) {
                  setState(() {
                    if (val) {
                      _selectedEquipmentIds.add(id);
                    } else {
                      _selectedEquipmentIds.remove(id);
                    }
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
        ],

        TextField(
          controller: _descriptionController,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'About Turf / Ground Rules (Optional)',
            hintText: 'Mention net height, non-marking shoes rule, parking info, etc.',
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
      ],
    );
  }

  // --- STEP 3: TURF PHOTOS ---
  Widget _buildStep3Photos(ThemeData theme, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 3 · Turf Photos',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Upload at least 1 real photo of your turf (up to 10 photos · auto-optimized from your phone).',
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _uploadingPhotos ? null : () => _pickAndUploadPhotos(fromCamera: false),
                icon: const Icon(Icons.photo_library_outlined, size: 19),
                label: const Text(
                  'Pick from Gallery',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _uploadingPhotos ? null : () => _pickAndUploadPhotos(fromCamera: true),
                icon: const Icon(Icons.camera_alt_outlined, size: 19),
                label: const Text(
                  'Take Photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),

        if (_uploadingPhotos) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Optimizing & uploading turf photo(s)...',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 18),

        if (_photos.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E2022) : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.3)),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.add_a_photo_outlined,
                  size: 44,
                  color: theme.colorScheme.primary.withValues(alpha: 0.6),
                ),
                const SizedBox(height: 10),
                const Text(
                  'No Turf Photos Added Yet',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  'Turfs with clear floodlight & pitch photos receive 3x more bookings.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Colors.grey[600]),
                ),
              ],
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _photos.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.2,
            ),
            itemBuilder: (ctx, idx) {
              final photo = _photos[idx];
              final photoId = photo['id'] as int;
              final url = ApiClient.formatImageUrl(photo['url']?.toString());
              final isCover = idx == 0;

              return ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Container(
                        color: Colors.grey[300],
                        child: const Icon(Icons.image_outlined, size: 36),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: isCover
                          ? Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'COVER',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            )
                          : InkWell(
                              onTap: () => _setCoverPhoto(photoId),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Set Cover',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: InkWell(
                        onTap: () => _deletePhoto(photoId),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.85),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.delete_outline, size: 16, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  // --- STEP 4: OPERATING HOURS & SLOT PRICING ---
  static const List<Map<String, String>> _timeOptions = [
    {'value': '00:00', 'label': '12:00 AM (Midnight)'},
    {'value': '05:00', 'label': '5:00 AM'},
    {'value': '06:00', 'label': '6:00 AM'},
    {'value': '07:00', 'label': '7:00 AM'},
    {'value': '08:00', 'label': '8:00 AM'},
    {'value': '09:00', 'label': '9:00 AM'},
    {'value': '10:00', 'label': '10:00 AM'},
    {'value': '16:00', 'label': '4:00 PM'},
    {'value': '17:00', 'label': '5:00 PM'},
    {'value': '21:00', 'label': '9:00 PM'},
    {'value': '22:00', 'label': '10:00 PM'},
    {'value': '23:00', 'label': '11:00 PM'},
    {'value': '23:59', 'label': '12:00 AM (Late Night)'},
  ];

  Widget _buildStep4SchedulePricing(ThemeData theme, bool isDark) {
    final presets = [
      {'label': '6 AM – 11 PM', 'from': '06:00', 'to': '23:00'},
      {'label': '6 AM – 12 AM', 'from': '06:00', 'to': '23:59'},
      {'label': '5 AM – 12 AM', 'from': '05:00', 'to': '23:59'},
      {'label': 'Open 24 Hours', 'from': '00:00', 'to': '23:59'},
    ];

    final fromOptions = [
      ..._timeOptions,
      if (!_timeOptions.any((o) => o['value'] == _openFrom))
        {'value': _openFrom, 'label': _openFrom},
    ];
    final toOptions = [
      ..._timeOptions,
      if (!_timeOptions.any((o) => o['value'] == _openTo))
        {'value': _openTo, 'label': _openTo},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 4 · Operating Hours & Slot Pricing',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Choose your daily booking hours and hourly turf price (₹). You can fine-tune peak/off-peak rates anytime.',
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),

        const Text(
          'Quick Operating Hours',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: presets.map((p) {
            final active = _openFrom == p['from'] && _openTo == p['to'];
            return ChoiceChip(
              label: Text(p['label']!),
              selected: active,
              selectedColor: theme.colorScheme.primary.withValues(alpha: 0.2),
              labelStyle: TextStyle(
                fontWeight: active ? FontWeight.bold : FontWeight.w500,
                color: active ? theme.colorScheme.primary : null,
              ),
              onSelected: (_) {
                setState(() {
                  _openFrom = p['from']!;
                  _openTo = p['to']!;
                });
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 14),

        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _openFrom,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Opens At',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                ),
                items: fromOptions
                    .map((o) => DropdownMenuItem(
                          value: o['value'],
                          child: Text(o['label']!, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _openFrom = v);
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _openTo,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Closes At',
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                ),
                items: toOptions
                    .map((o) => DropdownMenuItem(
                          value: o['value'],
                          child: Text(o['label']!, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _openTo = v);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),

        const Text(
          'Hourly Slot Pricing *',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E2022) : Colors.grey.shade200,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _pricingMode = 'flat'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _pricingMode == 'flat'
                          ? (isDark ? const Color(0xFF2B2E31) : Colors.white)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Same Rate All Week',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: _pricingMode == 'flat' ? theme.colorScheme.primary : Colors.grey,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _pricingMode = 'weekday_weekend'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _pricingMode == 'weekday_weekend'
                          ? (isDark ? const Color(0xFF2B2E31) : Colors.white)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Weekday / Weekend',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: _pricingMode == 'weekday_weekend' ? theme.colorScheme.primary : Colors.grey,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        TextField(
          controller: _weekdayRateController,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: _pricingMode == 'flat'
                ? 'Hourly Rate (All Days) *'
                : 'Weekday Hourly Rate (Mon – Fri) *',
            prefixText: '₹ ',
            suffixText: '/ hour',
            border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: ['600', '800', '1000', '1200', '1500', '2000'].map((amt) {
            return ActionChip(
              label: Text('₹$amt'),
              onPressed: () => setState(() => _weekdayRateController.text = amt),
            );
          }).toList(),
        ),

        if (_pricingMode == 'weekday_weekend') ...[
          const SizedBox(height: 16),
          TextField(
            controller: _weekendRateController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Weekend Hourly Rate (Sat – Sun) *',
              prefixText: '₹ ',
              suffixText: '/ hour',
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
        ],
      ],
    );
  }

  // --- STEP 5: PAYOUT, GST & SUBMIT ---
  Widget _buildStep5PayoutAndSubmit(ThemeData theme, bool isDark) {
    final readyChecks = [
      {'label': 'Venue & GPS Location', 'ok': _turfNameController.text.trim().isNotEmpty && _latitude != null},
      {'label': 'Sports Selected', 'ok': _selectedSportIds.isNotEmpty},
      {'label': 'Turf Photo Uploaded (Min 1)', 'ok': _photos.isNotEmpty},
      {'label': 'Operating Hours & Hourly Price', 'ok': (double.tryParse(_weekdayRateController.text.trim()) ?? 0) >= 50},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 5 · Payments, Payouts & Submit',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Configure how players can pay and optionally add your UPI / Bank account for instant settlements.',
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),

        // Readiness checklist card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E2022) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Onboarding Readiness Check',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              ...readyChecks.map((chk) {
                final ok = chk['ok'] == true;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Icon(
                        ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                        size: 17,
                        color: ok ? const Color(0xFF10B981) : Colors.orange,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          chk['label'].toString(),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: ok ? FontWeight.w500 : FontWeight.bold,
                            color: ok ? null : Colors.orange[800],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (_photos.isEmpty) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => setState(() => _currentStep = 2),
                  icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                  label: const Text('Go to Step 3 to Upload 1 Turf Photo'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Payment switches
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Accept Online Payments', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('UPI, Cards & Netbanking on TurfBooking', style: TextStyle(fontSize: 12)),
                value: _isOnlinePaymentActive,
                onChanged: (val) {
                  setState(() {
                    _isOnlinePaymentActive = val;
                    if (!_isOnlinePaymentActive && !_isPayAtLocationActive) {
                      _isPayAtLocationActive = true;
                    }
                  });
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Allow Pay at Turf / Venue', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Players can pay balance directly at venue', style: TextStyle(fontSize: 12)),
                value: _isPayAtLocationActive,
                onChanged: (val) {
                  setState(() {
                    _isPayAtLocationActive = val;
                    if (!_isOnlinePaymentActive && !_isPayAtLocationActive) {
                      _isOnlinePaymentActive = true;
                    }
                  });
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        const Text(
          'Payout Settlement Account (Optional)',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Add Later'),
              selected: _payoutMethod == 'skip',
              onSelected: (_) => setState(() => _payoutMethod = 'skip'),
            ),
            ChoiceChip(
              label: const Text('UPI ID'),
              selected: _payoutMethod == 'upi',
              onSelected: (_) => setState(() => _payoutMethod = 'upi'),
            ),
            ChoiceChip(
              label: const Text('Bank Account'),
              selected: _payoutMethod == 'bank',
              onSelected: (_) => setState(() => _payoutMethod = 'bank'),
            ),
          ],
        ),
        if (_payoutMethod == 'upi') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _upiIdController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Your UPI ID',
              hintText: 'e.g. yourname@okicici',
              prefixIcon: Icon(Icons.account_balance_wallet_outlined),
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
        ],
        if (_payoutMethod == 'bank') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _bankAccountNameController,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Account Holder Name',
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bankAccountNumberController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Bank Account Number',
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bankIfscController,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'IFSC Code (11 Characters)',
              hintText: 'e.g. HDFC0001234',
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
        ],
        const SizedBox(height: 18),

        // Optional GST
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Enable GST Invoice Billing (Optional)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Turn on only if your venue has a registered GSTIN', style: TextStyle(fontSize: 12)),
                value: _isGstBillingActive,
                onChanged: (val) => setState(() => _isGstBillingActive = val),
              ),
              if (_isGstBillingActive)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: TextField(
                    controller: _gstNumberController,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 15,
                    decoration: const InputDecoration(
                      counterText: '',
                      labelText: '15-Character GSTIN',
                      hintText: '27AAAAA0000A1Z5',
                      border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBottomActionBar(ThemeData theme, bool isDark) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        12 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2022) : Colors.white,
        border: Border(
          top: BorderSide(color: isDark ? Colors.white10 : Colors.grey.shade200),
        ),
      ),
      child: Row(
        children: [
          if (_currentStep > 0) ...[
            OutlinedButton(
              onPressed: _saving ? null : () => setState(() => _currentStep -= 1),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Back', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: ElevatedButton(
              onPressed: (_saving || _uploadingPhotos) ? null : _handlePrimaryStepButton,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Text(
                      _primaryButtonLabel(),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String _primaryButtonLabel() {
    switch (_currentStep) {
      case 0:
        return 'Next: Sports & Surface →';
      case 1:
        return 'Save & Add Photos →';
      case 2:
        return _photos.isEmpty ? 'Skip Photos for Now →' : 'Next: Hours & Pricing →';
      case 3:
        return 'Save & Final Step →';
      case 4:
      default:
        return _turfStatus == 'Approved'
            ? 'Save Turf Updates'
            : '🚀 Submit Turf for Verification';
    }
  }

  Future<void> _handlePrimaryStepButton() async {
    switch (_currentStep) {
      case 0:
        await _validateStep1AndAdvance();
        break;
      case 1:
        final ok = await _saveVenueStep();
        if (ok && mounted) setState(() => _currentStep = 2);
        break;
      case 2:
        setState(() => _currentStep = 3);
        break;
      case 3:
        final ok = await _saveSchedulePricingStep();
        if (ok && mounted) setState(() => _currentStep = 4);
        break;
      case 4:
      default:
        await _submitForVerification();
        break;
    }
  }
}
