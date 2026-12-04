import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '/app_localizations.dart';
import '/app_state.dart';
import '/main.dart' show NavBarController;
import '/models/saved_field.dart';
import '/risk_app_page/risk_helpers.dart';
import '/services/connectivity_service.dart';
import '/services/risk_briefing_service.dart';

const Color _kShell = Color(0xFFFFFDEA);

/// Settings section that lets the user save and manage their farm/field
/// locations ("My Fields"). Each field gets a cached risk chip and tapping it
/// jumps to the Risk tab focused on that field.
class MyFieldsSection extends StatelessWidget {
  const MyFieldsSection({super.key});

  @override
  Widget build(BuildContext context) {
    context.select<FFAppState, String>((s) => s.languageCode);
    final fields = context.select<FFAppState, List<SavedField>>(
        (s) => s.savedFields);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.agriculture_rounded,
                      color: Colors.black87, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    t('my_fields'),
                    style: const TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.black87,
                    ),
                  ),
                ],
              ),
              _AddFieldButton(),
            ],
          ),
          const SizedBox(height: 8),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: fields.isEmpty
                ? _EmptyHint()
                : Column(
                    children: [
                      for (final f in fields)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _FieldTile(field: f),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.03),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        t('my_fields_empty'),
        style: const TextStyle(
          fontFamily: 'Sora',
          fontSize: 13,
          color: Colors.black54,
          height: 1.4,
        ),
      ),
    );
  }
}

class _AddFieldButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => showAddFieldSheet(context),
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF388E3C),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: const Icon(Icons.add_location_alt_outlined, size: 18),
      label: Text(
        t('add_field'),
        style: const TextStyle(
            fontFamily: 'Sora', fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _FieldTile extends StatelessWidget {
  const _FieldTile({required this.field});
  final SavedField field;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: RiskBriefingService().revision,
      builder: (context, _, __) {
        final briefing = RiskBriefingService().cached(field.id);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.96, end: 1.0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          builder: (context, scale, child) =>
              Transform.scale(scale: scale, child: child),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                FFAppState().update(() {
                  FFAppState().activeFieldId = field.id;
                });
                // Jump to the Risk tab focused on this field.
                NavBarController.maybeOf(context)?.switchTo(1);
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF388E3C).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.place_rounded,
                          color: Color(0xFF388E3C), size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            field.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.black87,
                            ),
                          ),
                          Text(
                            '${field.lat.toStringAsFixed(3)}, ${field.lng.toStringAsFixed(3)}',
                            style: const TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 11.5,
                              color: Colors.black45,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (briefing != null) _RiskChip(score: briefing.score),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: t('discard'),
                      onPressed: () => _confirmDelete(context),
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 20, color: Colors.black38),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kShell,
        title: Text(t('remove_field_title'),
            style: const TextStyle(fontFamily: 'Sora')),
        content: Text(
          t('remove_field_body').replaceAll('{name}', field.name),
          style: const TextStyle(fontFamily: 'Sora'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                Text(t('cancel'), style: const TextStyle(fontFamily: 'Sora')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('discard'),
                style:
                    const TextStyle(fontFamily: 'Sora', color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      RiskBriefingService().remove(field.id);
      FFAppState().removeSavedField(field.id);
    }
  }
}

class _RiskChip extends StatelessWidget {
  const _RiskChip({required this.score});
  final double score;

  @override
  Widget build(BuildContext context) {
    final color = riskColor(score);
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '${(score * 100).round()}%',
        style: TextStyle(
          fontFamily: 'Sora',
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Bottom sheet to name a field and place its pin.
Future<void> showAddFieldSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: _kShell,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _AddFieldSheet(),
  );
}

class _AddFieldSheet extends StatefulWidget {
  const _AddFieldSheet();
  @override
  State<_AddFieldSheet> createState() => _AddFieldSheetState();
}

class _AddFieldSheetState extends State<_AddFieldSheet> {
  final TextEditingController _nameController = TextEditingController();
  gmaps.LatLng? _picked;
  bool _saving = false;
  bool _locating = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    setState(() => _locating = true);
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition()
          .timeout(const Duration(seconds: 10));
      setState(() => _picked = gmaps.LatLng(pos.latitude, pos.longitude));
    } catch (e) {
      debugPrint('[myFields] current location failed: $e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _picked == null) return;
    setState(() => _saving = true);

    final field = SavedField(
      id: const Uuid().v4(),
      name: name,
      lat: _picked!.latitude,
      lng: _picked!.longitude,
      createdAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
    FFAppState().addSavedField(field);

    // Best-effort: warm the cached briefing for this field if we're online so
    // the risk chip and offline Risk tab have data immediately.
    if (ConnectivityService().isOnline.value) {
      // ignore: unawaited_futures
      RiskBriefingService().refreshForLocation(
          key: field.id, lat: field.lat, lng: field.lng);
    }

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        _nameController.text.trim().isNotEmpty && _picked != null && !_saving;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              t('add_field'),
              style: const TextStyle(
                fontFamily: 'Sora',
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontFamily: 'Sora'),
              decoration: InputDecoration(
                labelText: t('field_name'),
                labelStyle: const TextStyle(fontFamily: 'Sora'),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Colors.black12),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Colors.black12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _picked == null
                        ? t('field_pick_hint')
                        : '${_picked!.latitude.toStringAsFixed(4)}, ${_picked!.longitude.toStringAsFixed(4)}',
                    style: const TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 12.5,
                        color: Colors.black54),
                  ),
                ),
                TextButton.icon(
                  onPressed: _locating ? null : _useCurrentLocation,
                  icon: _locating
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location_rounded, size: 16),
                  label: Text(
                    t('use_current_location'),
                    style: const TextStyle(fontFamily: 'Sora', fontSize: 12.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 220,
                child: gmaps.GoogleMap(
                  initialCameraPosition: gmaps.CameraPosition(
                    target: _picked ?? const gmaps.LatLng(15.0, 30.0),
                    zoom: _picked != null ? 9 : 2,
                  ),
                  onLongPress: (loc) => setState(() => _picked = loc),
                  onTap: (loc) => setState(() => _picked = loc),
                  markers: _picked == null
                      ? {}
                      : {
                          gmaps.Marker(
                            markerId: const gmaps.MarkerId('picked'),
                            position: _picked!,
                          ),
                        },
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                    Factory<PanGestureRecognizer>(
                        () => PanGestureRecognizer()),
                    Factory<ScaleGestureRecognizer>(
                        () => ScaleGestureRecognizer()),
                    Factory<TapGestureRecognizer>(
                        () => TapGestureRecognizer()),
                  },
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t('field_tap_map_hint'),
              style: const TextStyle(
                  fontFamily: 'Sora', fontSize: 11.5, color: Colors.black45),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: canSave ? _save : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF388E3C),
                  disabledBackgroundColor: Colors.grey.shade400,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        t('save_field'),
                        style: const TextStyle(
                            fontFamily: 'Sora', fontWeight: FontWeight.w600),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
