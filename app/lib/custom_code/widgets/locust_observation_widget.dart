// Automatic FlutterFlow imports
import '/backend/backend.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/actions/actions.dart' as action_blocks;
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import '/app_state.dart';
import '/app_localizations.dart';
import '/localization_helpers.dart';
import '/services/connectivity_service.dart';
import '/services/sighting_queue_service.dart';
import '/components/outbox_sheet.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:intl/intl.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:typed_data';
// google_fonts import removed — using locally bundled 'Sora' font instead

/// Top-level compile-time constant — every State instance shares the same
/// list rather than allocating a fresh List<String> + 195 String references
/// on each Community route mount.
const List<String> _kCountries = <String>[
  'Afghanistan',
  'Albania',
  'Algeria',
  'Andorra',
  'Angola',
  'Antigua and Barbuda',
  'Argentina',
  'Armenia',
  'Australia',
  'Austria',
  'Azerbaijan',
  'Bahamas',
  'Bahrain',
  'Bangladesh',
  'Barbados',
  'Belarus',
  'Belgium',
  'Belize',
  'Benin',
  'Bhutan',
  'Bolivia',
  'Bosnia and Herzegovina',
  'Botswana',
  'Brazil',
  'Brunei',
  'Bulgaria',
  'Burkina Faso',
  'Burundi',
  'Cabo Verde',
  'Cambodia',
  'Cameroon',
  'Canada',
  'Central African Republic',
  'Chad',
  'Chile',
  'China',
  'Colombia',
  'Comoros',
  'Congo',
  'Costa Rica',
  'Croatia',
  'Cuba',
  'Cyprus',
  'Czech Republic',
  'Democratic Republic of the Congo',
  'Denmark',
  'Djibouti',
  'Dominica',
  'Dominican Republic',
  'East Timor (Timor-Leste)',
  'Ecuador',
  'Egypt',
  'El Salvador',
  'Equatorial Guinea',
  'Eritrea',
  'Estonia',
  'Eswatini',
  'Ethiopia',
  'Fiji',
  'Finland',
  'France',
  'Gabon',
  'Gambia',
  'Georgia',
  'Germany',
  'Ghana',
  'Greece',
  'Grenada',
  'Guatemala',
  'Guinea',
  'Guinea-Bissau',
  'Guyana',
  'Haiti',
  'Honduras',
  'Hungary',
  'Iceland',
  'India',
  'Indonesia',
  'Iran',
  'Iraq',
  'Ireland',
  'Israel',
  'Italy',
  'Ivory Coast',
  'Jamaica',
  'Japan',
  'Jordan',
  'Kazakhstan',
  'Kenya',
  'Kiribati',
  'Kosovo',
  'Kuwait',
  'Kyrgyzstan',
  'Laos',
  'Latvia',
  'Lebanon',
  'Lesotho',
  'Liberia',
  'Libya',
  'Liechtenstein',
  'Lithuania',
  'Luxembourg',
  'Madagascar',
  'Malawi',
  'Malaysia',
  'Maldives',
  'Mali',
  'Malta',
  'Marshall Islands',
  'Mauritania',
  'Mauritius',
  'Mexico',
  'Micronesia',
  'Moldova',
  'Monaco',
  'Mongolia',
  'Montenegro',
  'Morocco',
  'Mozambique',
  'Myanmar',
  'Namibia',
  'Nauru',
  'Nepal',
  'Netherlands',
  'New Zealand',
  'Nicaragua',
  'Niger',
  'Nigeria',
  'North Korea',
  'North Macedonia',
  'Norway',
  'Oman',
  'Pakistan',
  'Palau',
  'Palestine',
  'Panama',
  'Papua New Guinea',
  'Paraguay',
  'Peru',
  'Philippines',
  'Poland',
  'Portugal',
  'Qatar',
  'Romania',
  'Russia',
  'Rwanda',
  'Saint Kitts and Nevis',
  'Saint Lucia',
  'Saint Vincent and the Grenadines',
  'Samoa',
  'San Marino',
  'Sao Tome and Principe',
  'Saudi Arabia',
  'Senegal',
  'Serbia',
  'Seychelles',
  'Sierra Leone',
  'Singapore',
  'Slovakia',
  'Slovenia',
  'Solomon Islands',
  'Somalia',
  'South Africa',
  'South Korea',
  'South Sudan',
  'Spain',
  'Sri Lanka',
  'Sudan',
  'Suriname',
  'Sweden',
  'Switzerland',
  'Syria',
  'Taiwan',
  'Tajikistan',
  'Tanzania',
  'Thailand',
  'Togo',
  'Tonga',
  'Trinidad and Tobago',
  'Tunisia',
  'Turkey',
  'Turkmenistan',
  'Tuvalu',
  'Uganda',
  'Ukraine',
  'United Arab Emirates',
  'United Kingdom',
  'United States',
  'Uruguay',
  'Uzbekistan',
  'Vanuatu',
  'Vatican City',
  'Venezuela',
  'Vietnam',
  'Yemen',
  'Zambia',
  'Zimbabwe',
];

const List<String> _kMaturityOptions = <String>['Mature', 'Immature'];
const List<String> _kBreedingOptions = <String>['Breeding', 'Not Breeding'];
const List<String> _kBehaviourOptions = <String>['Scattered', 'Groups', 'Swarms'];

/// Desert-locust life stages, ordered from earliest (most actionable for
/// control) to latest. The early stages — eggs and wingless "hopper bands" —
/// are the window where ground control is most effective, so we surface them
/// first.
const List<String> _kLifeStageOptions = <String>[
  'Egg',
  'Hopper band',
  'Fledgling',
  'Immature adult',
  'Mature adult',
  'Swarm',
];

/// Rough density / size estimate of the sighting, ordered from smallest to
/// largest infestation.
const List<String> _kDensityOptions = <String>[
  'Isolated',
  'Scattered',
  'Small group',
  'Dense band',
  'Large infestation',
];

/// Maximum size (bytes) accepted for an uploaded sighting photo. Kept in sync
/// with the Cloud Storage rules in `firebase/storage.rules`.
const int _kMaxPhotoBytes = 5 * 1024 * 1024;

/// Matches the main nav tabs’ shell (Home, Reports, Settings). The upload
/// form must not read [ThemeData.scaffoldBackgroundColor] or it stays dark
/// when the app theme is dark while the rest of the shell stays cream.
const Color _kShellBackground = Color(0xFFFFFDEA);

class LocustObservationWidget extends StatefulWidget {
  const LocustObservationWidget({
    Key? key,
    this.width,
    this.height,
    this.primaryColor,
    this.textColor,
    this.navigateToPage,
  }) : super(key: key);

  final double? width;
  final double? height;
  final Color? primaryColor;
  final Color? textColor;
  final String? navigateToPage;

  @override
  _LocustObservationWidgetState createState() =>
      _LocustObservationWidgetState();
}

class _LocustObservationWidgetState extends State<LocustObservationWidget> {
  // Form controllers
  final _formKey = GlobalKey<FormState>();
  final ScrollController _scrollController = ScrollController();

  // Map initialization state
  bool _mapInitialized = false;
  String? _mapInitError;

  // Form variables
  DateTime? _selectedDate;
  String? _selectedCountry;
  String? _selectedMaturity;
  String? _selectedBreeding;
  String? _selectedBehaviour;
  String? _selectedLifeStage;
  String? _selectedDensity;
  gmaps.LatLng? _selectedLocation;
  bool _useCurrentLocation = true;
  bool _isLoading = false;
  String? _locationError;

  // Optional sighting photo. We keep the decoded bytes (used for both the
  // preview and the upload, so it works on every platform) plus the picked
  // file's display name for accessibility/debugging.
  Uint8List? _photoBytes;
  String? _photoName;
  bool _isUploadingPhoto = false;
  final ImagePicker _imagePicker = ImagePicker();

  // Google Maps controller
  gmaps.GoogleMapController? _mapController;

  // Backed by [_kCountries] (top-level const). Getter keeps existing
  // references working without churn.
  List<String> get _countries => _kCountries;

  // Dropdown options — backed by top-level constants.
  List<String> get _maturityOptions => _kMaturityOptions;
  List<String> get _breedingOptions => _kBreedingOptions;
  List<String> get _behaviourOptions => _kBehaviourOptions;
  List<String> get _lifeStageOptions => _kLifeStageOptions;
  List<String> get _densityOptions => _kDensityOptions;

  @override
  void initState() {
    super.initState();

    // Country list is a top-level const ([_kCountries]) — no runtime
    // duplicate check needed; validate in tests instead.

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeMap();
    });
  }

  Future<void> _initializeMap() async {
    try {
      await Future.delayed(const Duration(milliseconds: 100));
      if (mounted) {
        setState(() {
          _mapInitialized = true;
          _mapInitError = null;
        });
      }
    } catch (e) {
      print('[LocustObservationWidget] Map initialization error: $e');
      if (mounted) {
        setState(() {
          _mapInitialized = false;
          _mapInitError = t('google_maps_api_not_configured');
        });
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _getCurrentLocation() async {
    setState(() {
      _isLoading = true;
      _locationError = null;
    });

    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() {
            _locationError = t('location_permissions_denied');
            _isLoading = false;
          });
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        setState(() {
          _locationError = t('location_permissions_permanently_denied');
          _isLoading = false;
        });
        return;
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      setState(() {
        _selectedLocation = gmaps.LatLng(position.latitude, position.longitude);
      });

      // Get country from coordinates using API
      await _updateCountryFromLocation(position.latitude, position.longitude);

      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _locationError = t('error_getting_location').replaceAll('{error}', e.toString());
        _isLoading = false;
      });
    }
  }

  Future<void> _updateCountryFromLocation(
      double latitude, double longitude) async {
    try {
      // Using BigDataCloud's free reverse geocoding API (no API key required)
      final url = Uri.parse(
          'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=$latitude&longitude=$longitude&localityLanguage=en');

      final response = await http.get(url).timeout(Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        String? detectedCountry = data['countryName'];

        if (detectedCountry != null && detectedCountry.isNotEmpty) {
          // Clean up the country name - remove "(the)" and other variants
          String cleanedCountry = detectedCountry
              .replaceAll('(the)', '')
              .replaceAll('(The)', '')
              .trim();

          // Try to match with our country list (case-insensitive)
          String matchedCountry = _countries.firstWhere(
            (country) => country.toLowerCase() == cleanedCountry.toLowerCase(),
            orElse: () => '',
          );

          // If no exact match, try to find partial match
          if (matchedCountry.isEmpty) {
            matchedCountry = _countries.firstWhere(
              (country) =>
                  country
                      .toLowerCase()
                      .contains(cleanedCountry.toLowerCase()) ||
                  cleanedCountry.toLowerCase().contains(country.toLowerCase()),
              orElse: () => '',
            );
          }

          if (mounted && matchedCountry.isNotEmpty) {
            setState(() {
              _selectedCountry = matchedCountry;
            });
          }
        }
      }
    } catch (e) {
      print(
          '[LocustObservationWidget] Error getting country from location: $e');
      // Fail silently - this is a convenience feature
    }
  }

  Widget _buildMapPicker() {
    if (!_mapInitialized || _mapInitError != null) {
      return Container(
        height: 250,
        decoration: BoxDecoration(
          border: Border.all(color: widget.primaryColor ?? Colors.black),
          borderRadius: BorderRadius.circular(8),
          color: Colors.grey[100],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_mapInitError != null) ...[
                Icon(Icons.error_outline, size: 48, color: Colors.red),
                SizedBox(height: 8),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    t('map_unavailable_please_use'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Sora',
                      color: Colors.red[700],
                    ),
                  ),
                ),
                SizedBox(height: 8),
                TextButton(
                  onPressed: _initializeMap,
                  child: Text(
                    t('retry'),
                    style: TextStyle(fontFamily: 'Sora'),
                  ),
                ),
              ] else ...[
                CircularProgressIndicator(),
                SizedBox(height: 8),
                Text(
                  t('initializing_map'),
                  style: TextStyle(fontFamily: 'Sora'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    try {
      return Column(
        children: [
          Container(
            height: 250,
            decoration: BoxDecoration(
              border: Border.all(color: widget.primaryColor ?? Colors.black),
              borderRadius: BorderRadius.circular(8),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: GestureDetector(
                onVerticalDragStart: (_) {},
                onHorizontalDragStart: (_) {},
                child: gmaps.GoogleMap(
                  onMapCreated: (controller) {
                    _mapController = controller;
                  },
                  initialCameraPosition: gmaps.CameraPosition(
                    target: gmaps.LatLng(0, 0),
                    zoom: 2,
                  ),
                  onLongPress: (gmaps.LatLng location) {
                    setState(() {
                      _selectedLocation = location;
                      _locationError = null;
                    });
                    _updateCountryFromLocation(
                        location.latitude, location.longitude);
                  },
                  markers: _selectedLocation != null
                      ? {
                          gmaps.Marker(
                            markerId: gmaps.MarkerId('selected'),
                            position: _selectedLocation!,
                          ),
                        }
                      : {},
                  gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                    Factory<PanGestureRecognizer>(
                      () => PanGestureRecognizer(),
                    ),
                    Factory<ScaleGestureRecognizer>(
                      () => ScaleGestureRecognizer(),
                    ),
                    Factory<TapGestureRecognizer>(
                      () => TapGestureRecognizer(),
                    ),
                    Factory<VerticalDragGestureRecognizer>(
                      () => VerticalDragGestureRecognizer(),
                    ),
                  },
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              t('long_press_map'),
              style: TextStyle(
                fontFamily: 'Sora',
                color: widget.textColor ?? Colors.black,
                fontSize: 12,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      );
    } catch (e) {
      print('[LocustObservationWidget] Map widget creation error: $e');
      return Container(
        height: 250,
        decoration: BoxDecoration(
          border: Border.all(color: widget.primaryColor ?? Colors.black),
          borderRadius: BorderRadius.circular(8),
          color: Colors.grey[100],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.map_outlined, size: 48, color: Colors.grey),
              SizedBox(height: 8),
              Text(
                t('map_temporarily_unavailable'),
                style: TextStyle(
                  fontFamily: 'Sora',
                  color: Colors.grey[700],
                ),
              ),
              SizedBox(height: 4),
              Text(
                t('please_use_current_location'),
                style: TextStyle(
                  fontFamily: 'Sora',
                  color: Colors.grey[600],
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      );
    }
  }

  Widget _buildDropdownField({
    required String label,
    required String? value,
    required List<String> options,
    required void Function(String?) onChanged,
    bool isRequired = false,
    String Function(String)? displayMapper,
  }) {
    final primaryColor = widget.primaryColor ?? Colors.black;
    final textColor = widget.textColor ?? Colors.black;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isRequired ? '$label *' : '$label (${t('optional')})',
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
        SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: value,
          isExpanded: true,
          dropdownColor: Colors.white,
          decoration: InputDecoration(
            filled: true,
            fillColor: _kShellBackground,
            border: OutlineInputBorder(
              borderSide: BorderSide(color: primaryColor),
              borderRadius: BorderRadius.circular(8),
            ),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: primaryColor),
              borderRadius: BorderRadius.circular(8),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: primaryColor, width: 2),
              borderRadius: BorderRadius.circular(8),
            ),
            hintStyle: TextStyle(fontFamily: 'Sora', color: Colors.black),
          ),
          hint: Text(
            '${t('select')} $label',
            style: TextStyle(fontFamily: 'Sora', color: Colors.black),
          ),
          items: options.map((option) {
            return DropdownMenuItem(
              value: option,
              child: Text(
                displayMapper != null ? displayMapper(option) : option,
                style: TextStyle(fontFamily: 'Sora', color: textColor),
                overflow: TextOverflow.ellipsis,
              ),
            );
          }).toList(),
          onChanged: onChanged,
          validator: isRequired
              ? (value) {
                  if (value == null || value.isEmpty) {
                    return '${t('please_select')} $label';
                  }
                  return null;
                }
              : null,
        ),
      ],
    );
  }

  // ── Photo capture ────────────────────────────────────────────────────────

  /// Presents an on-theme sheet letting the user pick a photo source, then
  /// loads the (compressed) image bytes into state for preview + upload.
  Future<void> _choosePhoto() async {
    FocusScope.of(context).unfocus();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: _kShellBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _buildPhotoSourceSheet(ctx),
    );
    if (source == null) return;
    await _pickPhoto(source);
  }

  Widget _buildPhotoSourceSheet(BuildContext ctx) {
    final primaryColor = widget.primaryColor ?? Colors.black;
    final textColor = widget.textColor ?? Colors.black;
    Widget option(IconData icon, String label, ImageSource source) {
      return ListTile(
        leading: Icon(icon, color: primaryColor),
        title: Text(
          label,
          style: TextStyle(
            fontFamily: 'Sora',
            color: textColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        onTap: () => Navigator.of(ctx).pop(source),
      );
    }

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 12, bottom: 4),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: primaryColor.withOpacity(0.3),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          option(Icons.photo_camera_outlined, t('take_photo'),
              ImageSource.camera),
          option(Icons.photo_library_outlined, t('choose_from_gallery'),
              ImageSource.gallery),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: source,
        // Client-side compression — keeps uploads small for low-bandwidth
        // field connections without needing an extra native plugin.
        imageQuality: 70,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.lengthInBytes > _kMaxPhotoBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                t('photo_upload_failed'),
                style: const TextStyle(fontFamily: 'Sora'),
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      if (mounted) {
        setState(() {
          _photoBytes = bytes;
          _photoName = file.name;
        });
      }
    } catch (e) {
      print('[LocustObservationWidget] Photo pick error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('photo_upload_failed'),
              style: const TextStyle(fontFamily: 'Sora'),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _removePhoto() {
    setState(() {
      _photoBytes = null;
      _photoName = null;
    });
  }

  /// Optional photo section. Animates between the "add" affordance and the
  /// captured-photo preview.
  Widget _buildPhotoSection() {
    final primaryColor = widget.primaryColor ?? Colors.black;
    final textColor = widget.textColor ?? Colors.black;
    final hasPhoto = _photoBytes != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${t('photo_section_label')} (${t('optional')})',
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          t('photo_help'),
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: 12,
            color: textColor.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 8),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.97, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            child: hasPhoto
                ? _buildPhotoPreview(primaryColor, textColor)
                : _buildAddPhotoButton(primaryColor, textColor),
          ),
        ),
      ],
    );
  }

  Widget _buildAddPhotoButton(Color primaryColor, Color textColor) {
    return InkWell(
      key: const ValueKey('add_photo'),
      onTap: _isLoading ? null : _choosePhoto,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 22),
        decoration: BoxDecoration(
          color: _kShellBackground,
          border: Border.all(color: primaryColor, width: 1.4),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Icon(Icons.add_a_photo_outlined, color: primaryColor, size: 30),
            const SizedBox(height: 8),
            Text(
              t('add_photo'),
              style: TextStyle(
                fontFamily: 'Sora',
                color: textColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotoPreview(Color primaryColor, Color textColor) {
    return Container(
      key: const ValueKey('photo_preview'),
      decoration: BoxDecoration(
        border: Border.all(color: primaryColor, width: 1.4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: Stack(
          children: [
            Semantics(
              image: true,
              label: _photoName ?? t('photo_attached'),
              child: Image.memory(
                _photoBytes!,
                width: double.infinity,
                height: 200,
                fit: BoxFit.cover,
              ),
            ),
            // Subtle gradient so the controls stay legible over any photo.
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.0),
                      Colors.black.withOpacity(0.35),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: Colors.black.withOpacity(0.55),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _isLoading ? null : _removePhoto,
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.close, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 8,
              child: Row(
                children: [
                  const Icon(Icons.check_circle,
                      color: Colors.white, size: 16),
                  const SizedBox(width: 6),
                  Text(
                    t('photo_attached'),
                    style: const TextStyle(
                      fontFamily: 'Sora',
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: Material(
                color: Colors.black.withOpacity(0.55),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _isLoading ? null : _choosePhoto,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.autorenew,
                            color: Colors.white, size: 16),
                        const SizedBox(width: 4),
                        Text(
                          t('replace_photo'),
                          style: const TextStyle(
                            fontFamily: 'Sora',
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Uploads the optional photo to Cloud Storage. Used by the web direct-submit
  /// path; on mobile the durable outbox owns photo upload.
  Future<({String? url, String? path})> _uploadPhotoIfAny(
      String installID) async {
    final bytes = _photoBytes;
    if (bytes == null) return (url: null, path: null);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path = 'sighting_photos/$installID/$ts.jpg';
    final ref = FirebaseStorage.instance.ref().child(path);
    await ref
        .putData(bytes, SettableMetadata(contentType: 'image/jpeg'))
        .timeout(const Duration(seconds: 30));
    final url = await ref.getDownloadURL();
    return (url: url, path: path);
  }

  /// Web has no sqflite outbox, so it keeps the original direct-to-Firestore
  /// submission path.
  Future<void> _submitObservationWeb() async {
    setState(() {
      _isLoading = true;
      _isUploadingPhoto = _photoBytes != null;
    });
    try {
      final DateTime scheduledTime =
          DateTime.now().add(const Duration(hours: 2));
      final String installID = FFAppState().installID;

      String? photoUrl;
      String? photoPath;
      if (_photoBytes != null) {
        try {
          final result = await _uploadPhotoIfAny(installID);
          photoUrl = result.url;
          photoPath = result.path;
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(t('photo_upload_failed'),
                  style: const TextStyle(fontFamily: 'Sora')),
              backgroundColor: Colors.orange[800],
            ));
          }
        } finally {
          if (mounted) setState(() => _isUploadingPhoto = false);
        }
      }

      await FirebaseFirestore.instance
          .collection('scheduledLocustObservations')
          .add(<String, dynamic>{
        'location':
            GeoPoint(_selectedLocation!.latitude, _selectedLocation!.longitude),
        'obsDate': Timestamp.fromDate(_selectedDate!),
        'Country': _selectedCountry!,
        'Maturity': _selectedMaturity ?? 'N/A',
        'Breeding': _selectedBreeding ?? 'N/A',
        'Behaviour': _selectedBehaviour ?? 'N/A',
        'LifeStage': _selectedLifeStage ?? 'N/A',
        'Density': _selectedDensity ?? 'N/A',
        'UCG': 'Yes',
        'scheduledTime': Timestamp.fromDate(scheduledTime),
        'isScheduled': true,
        'installID': installID,
        'Verified': '',
        if (photoUrl != null) 'photoUrl': photoUrl,
        if (photoPath != null) 'photoPath': photoPath,
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('observation_uploaded'),
            style: const TextStyle(fontFamily: 'Sora')),
        backgroundColor: Colors.green,
      ));
      _resetForm();
      if (widget.navigateToPage != null && widget.navigateToPage!.isNotEmpty) {
        Navigator.pushNamed(context, widget.navigateToPage!);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${t('error_scheduling_observation')} ${e.toString()}',
            style: const TextStyle(fontFamily: 'Sora')),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isUploadingPhoto = false;
        });
      }
    }
  }

  void _resetForm() {
    _formKey.currentState!.reset();
    setState(() {
      _selectedDate = null;
      _selectedCountry = null;
      _selectedMaturity = null;
      _selectedBreeding = null;
      _selectedBehaviour = null;
      _selectedLifeStage = null;
      _selectedDensity = null;
      _selectedLocation = null;
      _useCurrentLocation = true;
      _photoBytes = null;
      _photoName = null;
    });
  }

  Future<void> _submitObservation() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (_selectedLocation == null) {
      setState(() {
        _locationError = t('please_select_location');
      });
      return;
    }

    if (kIsWeb) {
      await _submitObservationWeb();
      return;
    }

    final bool online = ConnectivityService().isOnline.value;

    setState(() {
      _isLoading = true;
      // Only show the "uploading photo" affordance when we're actually going
      // to attempt the upload now (online + photo present).
      _isUploadingPhoto = online && _photoBytes != null;
    });

    try {
      // The "+2h review delay" is captured at submit time so a report queued
      // offline for days still carries its true timestamps once it syncs.
      final DateTime scheduledTime = DateTime.now().add(const Duration(hours: 2));
      final String installID = FFAppState().installID;

      // 1) Always persist to the durable outbox first. This never touches the
      //    network, so it succeeds whether the farmer is online or deep in a
      //    breeding zone with no signal.
      final String queueId = await SightingQueueService().enqueue(
        lat: _selectedLocation!.latitude,
        lng: _selectedLocation!.longitude,
        obsDate: _selectedDate!,
        scheduledTime: scheduledTime,
        country: _selectedCountry!,
        maturity: _selectedMaturity ?? 'N/A',
        breeding: _selectedBreeding ?? 'N/A',
        behaviour: _selectedBehaviour ?? 'N/A',
        lifeStage: _selectedLifeStage ?? 'N/A',
        density: _selectedDensity ?? 'N/A',
        installID: installID,
        photoBytes: _photoBytes,
      );

      // 2) Try to deliver immediately. When online this empties the queue at
      //    once so the UX matches the old direct-submit path.
      await SightingQueueService().flush();

      final bool stillQueued =
          SightingQueueService().items.value.any((e) => e.id == queueId);

      if (!mounted) return;

      if (stillQueued) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('saved_to_outbox'),
              style: const TextStyle(fontFamily: 'Sora'),
            ),
            backgroundColor: Colors.blueGrey[700],
            action: SnackBarAction(
              label: t('view_outbox'),
              textColor: Colors.white,
              onPressed: () => showOutboxSheet(context),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('observation_uploaded'),
              style: const TextStyle(fontFamily: 'Sora'),
            ),
            backgroundColor: Colors.green,
          ),
        );
      }

      _formKey.currentState!.reset();
      setState(() {
        _selectedDate = null;
        _selectedCountry = null;
        _selectedMaturity = null;
        _selectedBreeding = null;
        _selectedBehaviour = null;
        _selectedLifeStage = null;
        _selectedDensity = null;
        _selectedLocation = null;
        _useCurrentLocation = true;
        _photoBytes = null;
        _photoName = null;
      });

      if (widget.navigateToPage != null && widget.navigateToPage!.isNotEmpty) {
        Navigator.pushNamed(context, widget.navigateToPage!);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${t('error_scheduling_observation')} ${e.toString()}',
            style: const TextStyle(fontFamily: 'Sora'),
          ),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isUploadingPhoto = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Watch app state so UI labels update on language change.
    context.select<FFAppState, String>((s) => s.languageCode);

    final primaryColor = widget.primaryColor ?? Colors.black;
    final textColor = widget.textColor ?? Colors.black;

    return Container(
      width: widget.width,
      decoration: BoxDecoration(
        color: _kShellBackground.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('report_locust_sighting'),
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              ),
              SizedBox(height: 20),

              // Location Section
              Text(
                '${t('location_label')} *',
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
              SizedBox(height: 8),

              RadioListTile<bool>(
                title: Text(
                  t('current_location'),
                  style: TextStyle(
                    fontFamily: 'Sora',
                    color: _useCurrentLocation ? textColor : Colors.grey,
                    fontSize: 14,
                  ),
                ),
                value: true,
                groupValue: _useCurrentLocation,
                activeColor: primaryColor,
                dense: true,
                contentPadding: EdgeInsets.zero,
                onChanged: (value) {
                  setState(() {
                    _useCurrentLocation = value!;
                    if (_useCurrentLocation) {
                      _getCurrentLocation();
                    }
                  });
                },
              ),
              RadioListTile<bool>(
                title: Text(
                  t('pick_on_map'),
                  style: TextStyle(
                    fontFamily: 'Sora',
                    color: !_useCurrentLocation ? textColor : Colors.grey,
                    fontSize: 14,
                  ),
                ),
                value: false,
                groupValue: _useCurrentLocation,
                activeColor: primaryColor,
                dense: true,
                contentPadding: EdgeInsets.zero,
                onChanged: (_mapInitError != null)
                    ? null
                    : (value) {
                        setState(() {
                          _useCurrentLocation = value!;
                        });
                      },
              ),
              if (_mapInitError != null)
                Padding(
                  padding: EdgeInsets.only(left: 16, top: 4),
                  child: Text(
                    t('map_unavailable_use_current'),
                    style: TextStyle(
                      fontFamily: 'Sora',
                      color: Colors.orange[700],
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),

              if (_useCurrentLocation) ...[
                ElevatedButton(
                  onPressed: _isLoading ? null : _getCurrentLocation,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryColor,
                    padding: EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    _selectedLocation != null
                        ? 'Lat: ${_selectedLocation!.latitude.toStringAsFixed(4)}, Lng: ${_selectedLocation!.longitude.toStringAsFixed(4)}'
                        : t('get_current_location'),
                    style: TextStyle(fontFamily: 'Sora', color: Colors.white),
                  ),
                ),
              ] else ...[
                _buildMapPicker(),
                if (_selectedLocation != null)
                  Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      '${t('selected_colon')} ${_selectedLocation!.latitude.toStringAsFixed(4)}, ${_selectedLocation!.longitude.toStringAsFixed(4)}',
                      style: TextStyle(
                        fontFamily: 'Sora',
                        color: textColor,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],

              if (_locationError != null)
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    _locationError!,
                    style: TextStyle(
                      fontFamily: 'Sora',
                      color: Colors.red,
                      fontSize: 12,
                    ),
                  ),
                ),

              SizedBox(height: 20),

              // Observation Date
              Text(
                '${t('observation_date')} *',
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
              SizedBox(height: 8),
              InkWell(
                onTap: () async {
                  final DateTime? picked = await showDatePicker(
                    context: context,
                    initialDate: DateTime.now(),
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                    builder: (context, child) {
                      return Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: ColorScheme.light(
                            primary: primaryColor,
                          ),
                          textTheme: Theme.of(context).textTheme.apply(
                            fontFamily: 'Sora',
                          ),
                        ),
                        child: child!,
                      );
                    },
                  );
                  if (picked != null) {
                    setState(() {
                      _selectedDate = picked;
                    });
                  }
                },
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                  decoration: BoxDecoration(
                    color: _kShellBackground,
                    border: Border.all(color: primaryColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _selectedDate != null
                              ? DateFormat('dd/MM/yyyy').format(_selectedDate!)
                              : t('select_date'),
                          style: TextStyle(
                            fontFamily: 'Sora',
                            color:
                                _selectedDate != null ? textColor : Colors.grey,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(Icons.calendar_today, color: primaryColor),
                    ],
                  ),
                ),
              ),
              if (_selectedDate == null)
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    t('please_select_date'),
                    style: TextStyle(
                      fontFamily: 'Sora',
                      color: Colors.red,
                      fontSize: 12,
                    ),
                  ),
                ),

              SizedBox(height: 20),

              // Country Dropdown
              _buildDropdownField(
                label: t('country'),
                value: _selectedCountry,
                options: _countries,
                onChanged: (value) {
                  setState(() {
                    _selectedCountry = value;
                  });
                },
                isRequired: true,
                displayMapper: tCountry,
              ),

              SizedBox(height: 20),

              // Life Stage Dropdown — the most control-relevant attribute:
              // early stages (eggs / hopper bands) are the actionable window.
              _buildDropdownField(
                label: t('life_stage'),
                value: _selectedLifeStage,
                options: _lifeStageOptions,
                onChanged: (value) {
                  setState(() {
                    _selectedLifeStage = value;
                  });
                },
                displayMapper: tLifeStage,
              ),

              SizedBox(height: 20),

              // Density / Size Dropdown
              _buildDropdownField(
                label: t('density_size'),
                value: _selectedDensity,
                options: _densityOptions,
                onChanged: (value) {
                  setState(() {
                    _selectedDensity = value;
                  });
                },
                displayMapper: tDensity,
              ),

              SizedBox(height: 20),

              // Maturity Dropdown
              _buildDropdownField(
                label: t('maturity'),
                value: _selectedMaturity,
                options: _maturityOptions,
                onChanged: (value) {
                  setState(() {
                    _selectedMaturity = value;
                  });
                },
                displayMapper: tMaturity,
              ),

              SizedBox(height: 20),

              // Breeding Status Dropdown
              _buildDropdownField(
                label: t('breeding_status'),
                value: _selectedBreeding,
                options: _breedingOptions,
                onChanged: (value) {
                  setState(() {
                    _selectedBreeding = value;
                  });
                },
                displayMapper: tBreeding,
              ),

              SizedBox(height: 20),

              // Behaviour Dropdown
              _buildDropdownField(
                label: t('behaviour'),
                value: _selectedBehaviour,
                options: _behaviourOptions,
                onChanged: (value) {
                  setState(() {
                    _selectedBehaviour = value;
                  });
                },
                displayMapper: tBehaviour,
              ),

              SizedBox(height: 20),

              // Optional photo
              _buildPhotoSection(),

              SizedBox(height: 30),

              // Submit Button
              ElevatedButton(
                onPressed: _isLoading
                    ? null
                    : () {
                        if (_selectedDate == null) {
                          setState(() {});
                          return;
                        }
                        _submitObservation();
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryColor,
                  padding: EdgeInsets.symmetric(vertical: 16, horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: _isLoading
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          ),
                          if (_isUploadingPhoto) ...[
                            SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                t('uploading_photo'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Sora',
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ],
                      )
                    : ValueListenableBuilder<bool>(
                        valueListenable: ConnectivityService().isOnline,
                        builder: (context, online, _) {
                          return AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                  scale: Tween<double>(begin: 0.96, end: 1.0)
                                      .animate(anim),
                                  child: child),
                            ),
                            child: Row(
                              key: ValueKey<bool>(online),
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!online) ...[
                                  const Icon(Icons.cloud_off_rounded,
                                      color: Colors.white, size: 20),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    online
                                        ? t('upload_observation_for_review')
                                        : t('save_to_outbox_button'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontFamily: 'Sora',
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),

              // Bottom padding
              SizedBox(height: 100),
            ],
          ),
        ),
      ),
    );
  }
}
