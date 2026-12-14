import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/places_service.dart';

/// Full-screen pin-drop map for adding a community meetup place.
///
/// The map is used only to show a location and drop a pin; there is no
/// Google Places / Autocomplete lookup. The typed name plus the dropped pin are
/// saved as an `unverified` place and returned to the caller on success.
class PlacePickerPage extends StatefulWidget {
  const PlacePickerPage({
    super.key,
    required this.service,
    required this.universityId,
    required this.universityName,
    this.universityCenter,
    this.initialName = '',
    this.maxRadiusKm = 3,
  });

  final PlacesService service;
  final String universityId;
  final String universityName;
  final LatLng? universityCenter;
  final String initialName;
  final double maxRadiusKm;

  @override
  State<PlacePickerPage> createState() => _PlacePickerPageState();
}

class _PlacePickerPageState extends State<PlacePickerPage> {
  final _nameController = TextEditingController();
  final _mapController = MapController();

  // Fallback centre (Kampala) when the university has no stored coordinates.
  static const LatLng _fallbackCenter = LatLng(0.3476, 32.5825);

  late LatLng _center;
  late LatLng _point;
  bool _saving = false;

  LatLng get _effectiveCenter => widget.universityCenter ?? _fallbackCenter;

  @override
  void initState() {
    super.initState();
    _center = _effectiveCenter;
    _point = _center;
    _nameController.text = widget.initialName;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  double get _distanceKm =>
      const Distance().as(LengthUnit.Kilometer, _center, _point);

  bool get _outsideRadius => _distanceKm > widget.maxRadiusKm;

  void _recenter() {
    setState(() => _point = _center);
    _mapController.move(_center, _mapController.camera.zoom);
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      _showMessage('Give the place a name (at least 2 characters).');
      return;
    }
    if (name.length > 60) {
      _showMessage('Keep the name under 60 characters.');
      return;
    }
    if (_outsideRadius) {
      _showMessage(
        'Move the pin within ${widget.maxRadiusKm.toStringAsFixed(0)} km of '
        '${widget.universityName}.',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      // Guard against near-duplicates: offer the existing spot first.
      final similar = await widget.service.findSimilar(
        name,
        universityId: widget.universityId,
        limit: 3,
      );
      if (!mounted) return;

      if (similar.isNotEmpty) {
        final choice = await _promptDuplicate(name, similar);
        if (!mounted) return;
        if (choice == null) {
          // Dismissed: keep the form open so nothing is lost.
          setState(() => _saving = false);
          return;
        }
        if (choice is SimilarPlace) {
          final existing = await widget.service.fetchPlaceById(choice.placeId);
          if (!mounted) return;
          Navigator.of(context).pop(existing);
          return;
        }
      }

      final place = await widget.service.createPlace(
        name: name,
        universityId: widget.universityId,
        latitude: _point.latitude,
        longitude: _point.longitude,
      );
      if (!mounted) return;
      Navigator.of(context).pop(place);
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } on AuthException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not save the place. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Shows the "Did you mean" prompt. Returns the chosen [SimilarPlace], `true`
  /// to create the new place anyway, or `null` if the user backed out.
  Future<Object?> _promptDuplicate(String typedName, List<SimilarPlace> similar) {
    final theme = Theme.of(context);
    return showDialog<Object?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Did you mean?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Campy already has similar meetup spots near '
              '${widget.universityName}.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            for (final place in similar)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.place_outlined),
                title: Text(place.name),
                subtitle: Text('${(place.similarity * 100).round()}% match'),
                onTap: () => Navigator.of(context).pop(place),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Add "$typedName" anyway'),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Drop a pin')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Place name',
                hintText: 'e.g. North Hall',
                prefixIcon: Icon(Icons.place_outlined),
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _effectiveCenter,
                    initialZoom: 16,
                    minZoom: 12,
                    maxZoom: 19,
                    onTap: (_, point) => setState(() => _point = point),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.campy.app.campy',
                    ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _point,
                          width: 48,
                          height: 48,
                          alignment: Alignment.topCenter,
                          child: Icon(
                            Icons.location_pin,
                            size: 44,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        Marker(
                          point: _center,
                          width: 20,
                          height: 20,
                          child: Icon(
                            Icons.school,
                            size: 18,
                            color: theme.colorScheme.secondary,
                          ),
                        ),
                      ],
                    ),
                    RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ],
                    ),
                    Positioned(
                      right: 12,
                      bottom: 90,
                      child: FloatingActionButton.small(
                        heroTag: 'recenter',
                        tooltip: 'Centre on ${widget.universityName}',
                        onPressed: _recenter,
                        child: const Icon(Icons.my_location),
                      ),
                    ),
                  ],
                ),
                Positioned(
                  left: 12,
                  top: 12,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        'Tap the map to move the pin',
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_distanceKm.toStringAsFixed(2)} km from '
                    '${widget.universityName}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _outsideRadius
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_outsideRadius)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Pins must stay within ${widget.maxRadiusKm.toStringAsFixed(0)} km of campus.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check),
                    label: Text(_saving ? 'Saving...' : 'Save this place'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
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
}
