import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class UniversityEntry {
  const UniversityEntry({
    required this.slug,
    required this.name,
    required this.abbreviation,
    required this.domain,
    required this.city,
    required this.district,
    required this.logoPath,
    required this.hasLogo,
    required this.latitude,
    required this.longitude,
    this.branches = const <String>[],
  });

  final String slug;
  final String name;
  final String? abbreviation;
  final String? domain;
  final String? city;
  final String? district;
  final String? logoPath;
  final bool hasLogo;
  final double? latitude;
  final double? longitude;

  /// Campus cities for a multi-branch institution, e.g. `['Kampala',
  /// 'Luweero']`. Empty for single-campus institutions; the picker then offers
  /// one suggestion under the plain name.
  final List<String> branches;

  String get locationLabel {
    final parts = <String>{
      if (city != null && city!.trim().isNotEmpty) city!.trim(),
      if (district != null && district!.trim().isNotEmpty) district!.trim(),
    };
    return parts.isEmpty ? 'Uganda' : parts.join(', ');
  }

  factory UniversityEntry.fromJson(Map<String, dynamic> json) {
    final logoPath = json['logo_path'] as String?;
    return UniversityEntry(
      slug: json['slug'] as String? ?? '',
      name: json['name'] as String? ?? '',
      abbreviation: json['abbreviation'] as String?,
      domain: json['domain'] as String?,
      city: json['city'] as String?,
      district: json['district'] as String?,
      logoPath: json['has_logo'] == true ? logoPath : null,
      hasLogo: json['has_logo'] == true && logoPath != null,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      branches:
          (json['branches'] as List<dynamic>?)
              ?.whereType<String>()
              .map((branch) => branch.trim())
              .where((branch) => branch.isNotEmpty)
              .toList(growable: false) ??
          const <String>[],
    );
  }
}

class UniversityDirectory {
  const UniversityDirectory._();

  static Future<List<UniversityEntry>> load() async {
    try {
      final text = await rootBundle.loadString(
        'public/logos/universities/manifest.json',
      );
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      final entries = decoded['institutions'] as List<dynamic>? ?? const [];
      return entries
          .whereType<Map<String, dynamic>>()
          .map(UniversityEntry.fromJson)
          .where((entry) => entry.name.isNotEmpty)
          .toList(growable: false);
    } on FlutterError {
      return const [];
    } on FormatException {
      return const [];
    } on TypeError {
      return const [];
    }
  }
}

class UniversityLogo extends StatelessWidget {
  const UniversityLogo({
    super.key,
    required this.name,
    this.slug,
    this.abbreviation,
    this.logoPath,
    this.hasLogo = false,
    this.size = 40,
  });

  final String name;
  final String? slug;
  final String? abbreviation;
  final String? logoPath;
  final bool hasLogo;
  final double size;

  static const _tints = <(Color, Color)>[
    (Color(0xFFE7F0F6), Color(0xFF245A78)),
    (Color(0xFFF9EADB), Color(0xFF8A4F24)),
    (Color(0xFFE5F1EC), Color(0xFF28664E)),
    (Color(0xFFF3E8F0), Color(0xFF764667)),
    (Color(0xFFE9EAF7), Color(0xFF454E83)),
    (Color(0xFFF5E7E4), Color(0xFF8B4337)),
  ];

  String get _monogram {
    final abbreviation = this.abbreviation?.trim();
    if (abbreviation != null && abbreviation.isNotEmpty) {
      final compact = abbreviation.toUpperCase().replaceAll(
        RegExp(r'[^A-Z0-9]'),
        '',
      );
      if (compact.isNotEmpty) {
        return compact.substring(0, compact.length.clamp(0, 3));
      }
    }

    const ignored = {'university', 'college', 'the', 'of', 'in', 'and', 'for'};
    final words = name
        .split(RegExp(r'\s+'))
        .where(
          (word) => word.isNotEmpty && !ignored.contains(word.toLowerCase()),
        )
        .toList();
    if (words.isEmpty) return '';
    return words
        .take(3)
        .map((word) => word.characters.first.toUpperCase())
        .join();
  }

  (Color, Color) get _tint {
    final value = '${slug ?? ''}-$name'.toLowerCase();
    var hash = 2166136261;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0xFFFFFFFF;
    }
    return _tints[hash % _tints.length];
  }

  Widget _fallback() {
    final tint = _tint;
    final monogram = _monogram;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.$1,
        borderRadius: BorderRadius.circular(8),
      ),
      child: monogram.isEmpty
          ? Icon(Icons.school_outlined, size: size * 0.55, color: tint.$2)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Text(
                  monogram,
                  maxLines: 1,
                  style: TextStyle(
                    color: tint.$2,
                    fontSize: size * 0.38,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: name,
    image: true,
    child: SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: hasLogo && logoPath != null
            ? Image.asset(
                logoPath!,
                width: size,
                height: size,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => _fallback(),
              )
            : _fallback(),
      ),
    ),
  );
}
