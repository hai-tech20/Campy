import 'dart:async';

import 'package:flutter/material.dart';

import '../services/places_service.dart';

/// Type-to-suggest meetup location field.
///
/// Suggestions come only from Campy's own saved places: the local cache is
/// shown instantly, then merged with the ranked `search_places` RPC results.
/// Selecting a suggestion attaches its saved pin with no map step.
class PlaceSuggestionField extends StatefulWidget {
  const PlaceSuggestionField({
    super.key,
    required this.service,
    required this.universityId,
    required this.onPlaceSelected,
    required this.onCreatePlaceRequested,
    required this.onChooseOnMap,
    this.label = 'Meetup location',
    this.hintText = 'e.g. North Hall',
    this.enabled = true,
  });

  final PlacesService service;
  final String universityId;
  final ValueChanged<PlaceSuggestion> onPlaceSelected;
  final ValueChanged<String> onCreatePlaceRequested;
  final VoidCallback onChooseOnMap;
  final String label;
  final String hintText;
  final bool enabled;

  @override
  State<PlaceSuggestionField> createState() => _PlaceSuggestionFieldState();
}

class _PlaceSuggestionFieldState extends State<PlaceSuggestionField> {
  final TextEditingController _controller = TextEditingController();

  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = const [];
  bool _showPanel = false;
  int _requestId = 0;

  static const Duration _debounceDelay = Duration(milliseconds: 250);
  static const int _minChars = 2;
  static const int _limit = 5;

  @override
  void initState() {
    super.initState();
    // Warm the cache so the first keystrokes already have local matches.
    widget.service.warmCache(widget.universityId);
    widget.service.watchUniversity(widget.universityId);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();

    if (value.trim().length < _minChars) {
      setState(() {
        _suggestions = const [];
        _showPanel = false;
      });
      return;
    }

    // Instant local results, then a debounced server merge.
    final local = widget.service.searchLocal(
      widget.universityId,
      value,
      limit: _limit,
    );
    setState(() {
      _suggestions = local;
      _showPanel = true;
    });

    final requestId = ++_requestId;
    _debounce = Timer(_debounceDelay, () async {
      final merged = await widget.service.suggest(
        value,
        universityId: widget.universityId,
        limit: _limit,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() => _suggestions = merged);
    });
  }

  void _select(PlaceSuggestion suggestion) {
    _controller.text = suggestion.place.name;
    _requestId++;
    setState(() {
      _suggestions = const [];
      _showPanel = false;
    });
    FocusScope.of(context).unfocus();
    widget.onPlaceSelected(suggestion);
  }

  void _addNew() {
    final typed = _controller.text.trim();
    if (typed.isEmpty) return;
    _requestId++;
    setState(() {
      _suggestions = const [];
      _showPanel = false;
    });
    FocusScope.of(context).unfocus();
    widget.onCreatePlaceRequested(typed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typed = _controller.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          enabled: widget.enabled,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hintText,
            prefixIcon: const Icon(Icons.place_outlined),
            suffixIcon: IconButton(
              tooltip: 'Choose on map',
              icon: const Icon(Icons.map_outlined),
              onPressed: widget.enabled ? widget.onChooseOnMap : null,
            ),
          ),
        ),
        if (_showPanel)
          Card(
            margin: const EdgeInsets.only(top: 8),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_suggestions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Text(
                      'No saved places match yet.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                for (final suggestion in _suggestions)
                  _SuggestionTile(
                    suggestion: suggestion,
                    onTap: () => _select(suggestion),
                  ),
                if (_suggestions.isNotEmpty) const Divider(height: 1),
                if (typed.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.add_location_alt_outlined),
                    title: Text('Add "$typed" as a new place'),
                    onTap: _addNew,
                  ),
                ListTile(
                  leading: const Icon(Icons.map_outlined),
                  title: const Text('Choose on map'),
                  onTap: widget.onChooseOnMap,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({required this.suggestion, required this.onTap});

  final PlaceSuggestion suggestion;
  final VoidCallback onTap;

  String _subtitle() {
    final parts = <String>[
      if (suggestion.place.isVerified) 'Verified',
      if (!suggestion.isOwnUniversity &&
          (suggestion.place.universityName ?? '').trim().isNotEmpty)
        suggestion.place.universityName!.trim(),
      if (suggestion.place.useCount > 0) 'Used ${suggestion.place.useCount}x',
    ];
    return parts.isEmpty ? 'Saved place' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(
        suggestion.place.isVerified ? Icons.verified : Icons.place,
        color: suggestion.place.isVerified
            ? theme.colorScheme.secondary
            : null,
      ),
      title: Text(
        suggestion.place.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _subtitle(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: suggestion.match == PlaceMatch.prefix
          ? null
          : Text(
              '${(suggestion.similarity * 100).round()}%',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      onTap: onTap,
    );
  }
}
