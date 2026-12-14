import 'package:flutter/material.dart';

import 'university_logo.dart';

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

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Autocomplete<UniversityEntry>(
        initialValue: TextEditingValue(text: widget.initialValue),
        displayStringForOption: (entry) => entry.name,
        optionsBuilder: (value) {
          final query = value.text.trim().toLowerCase();
          if (query.isEmpty) return const Iterable<UniversityEntry>.empty();
          return widget.institutions
              .where(
                (entry) =>
                    entry.name.toLowerCase().contains(query) ||
                    (entry.abbreviation?.toLowerCase().contains(query) ??
                        false),
              )
              .take(8);
        },
        onSelected: (entry) {
          setState(() => _typedValue = entry.name);
          widget.onChanged(entry.name);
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
                  final entry = options.elementAt(index);
                  return ListTile(
                    leading: UniversityLogo(
                      name: entry.name,
                      slug: entry.slug,
                      abbreviation: entry.abbreviation,
                      logoPath: entry.logoPath,
                      hasLogo: entry.hasLogo,
                    ),
                    title: Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(entry.locationLabel, maxLines: 1),
                    onTap: () => onSelected(entry),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      if (_typedValue.trim().isNotEmpty &&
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
