import 'package:flutter/material.dart';

import 'university_logo.dart';

/// A single row in the suggestion list. A multi-branch institution surfaces one
/// option per branch so e.g. "Ndejje University" offers both a Kampala and a
/// Luweero suggestion, each keeping the institution's badge and identity.
class _UniversityOption {
  const _UniversityOption(this.entry, this.label);

  final UniversityEntry entry;

  /// What the option reads, e.g. `Ndejje University — Luweero`.
  final String label;

  /// The value saved on the profile: the plain institution name, so members on
  /// different branches of the same institution still connect.
  String get value => entry.name;
}

class UniversityPicker extends StatefulWidget {
  const UniversityPicker({
    super.key,
    required this.institutions,
    required this.onChanged,
    this.initialValue = '',
  });

  final List<UniversityEntry> institutions;
  final ValueChanged<String> onChanged;
  final String initialValue;

  @override
  State<UniversityPicker> createState() => _UniversityPickerState();
}

class _UniversityPickerState extends State<UniversityPicker> {
  String _typedValue = '';

  @override
  void initState() {
    super.initState();
    _typedValue = widget.initialValue;
  }

  bool _matches(_UniversityOption option, String query) {
    final entry = option.entry;
    return option.label.toLowerCase().contains(query) ||
        (entry.abbreviation?.toLowerCase().contains(query) ?? false);
  }

  List<_UniversityOption> _optionsFor(String query) {
    if (query.isEmpty) return const <_UniversityOption>[];
    final results = <_UniversityOption>[];
    for (final entry in widget.institutions) {
      final branches = entry.branches;
      if (branches.isEmpty) {
        final option = _UniversityOption(entry, entry.name);
        if (_matches(option, query)) results.add(option);
      } else {
        for (final branch in branches) {
          final option = _UniversityOption(entry, '${entry.name} — $branch');
          if (_matches(option, query)) results.add(option);
        }
      }
      if (results.length >= 8) break;
    }
    return results.take(8).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Autocomplete<_UniversityOption>(
        initialValue: TextEditingValue(text: widget.initialValue),
        displayStringForOption: (option) => option.label,
        optionsBuilder: (value) =>
            _optionsFor(value.text.trim().toLowerCase()),
        onSelected: (option) {
          setState(() => _typedValue = option.label);
          widget.onChanged(option.value);
        },
        fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
          return TextField(
            controller: controller,
            focusNode: focusNode,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              labelText: 'University or institution',
              hintText: 'Type a name to see suggestions',
              prefixIcon: Icon(Icons.school_outlined),
            ),
            onChanged: (value) {
              setState(() => _typedValue = value);
            },
            onSubmitted: (_) {
              onFieldSubmitted();
              if (_typedValue.trim().isNotEmpty) {
                widget.onChanged(_typedValue.trim());
              }
            },
          );
        },
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 5,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options.elementAt(index);
                  final entry = option.entry;
                  return ListTile(
                    leading: UniversityLogo(
                      name: entry.name,
                      slug: entry.slug,
                      abbreviation: entry.abbreviation,
                      logoPath: entry.logoPath,
                      hasLogo: entry.hasLogo,
                    ),
                    title: Text(
                      option.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      entry.branches.isEmpty
                          ? entry.locationLabel
                          : '${entry.branches.length} campuses',
                      maxLines: 1,
                    ),
                    onTap: () => onSelected(option),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      if (_typedValue.trim().isNotEmpty &&
          !_optionsFor(
            _typedValue.trim().toLowerCase(),
          ).any((option) => option.label.toLowerCase() ==
              _typedValue.trim().toLowerCase()) &&
          !widget.institutions.any(
            (entry) =>
                entry.name.toLowerCase() == _typedValue.trim().toLowerCase(),
          ))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => widget.onChanged(_typedValue.trim()),
            icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
            label: const Text('Use this name'),
          ),
        ),
    ],
  );
}
