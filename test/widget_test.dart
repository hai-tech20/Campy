// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campy/campy_app.dart';
import 'package:campy/widgets/university_logo.dart';
import 'package:campy/widgets/university_picker.dart';

void main() {
  test('campus proximity leads feed ranking, then ratings break ties', () {
    expect(
      compareCampusFeedListings(
        leftDistanceKm: 2,
        rightDistanceKm: 20,
        leftRatingCount: 1,
        rightRatingCount: 100,
        leftRatingAverage: 3,
        rightRatingAverage: 5,
        leftOriginalOrder: 1,
        rightOriginalOrder: 0,
      ),
      lessThan(0),
    );
    expect(
      compareCampusFeedListings(
        leftDistanceKm: 5,
        rightDistanceKm: 5,
        leftRatingCount: 8,
        rightRatingCount: 3,
        leftRatingAverage: 4,
        rightRatingAverage: 5,
        leftOriginalOrder: 1,
        rightOriginalOrder: 0,
      ),
      lessThan(0),
    );
  });

  testWidgets('marketplace loads and theme can be switched', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const CampyApplication());
    await tester.pump();

    expect(find.text('Showing'), findsOneWidget);
    expect(find.text('No listings yet'), findsOneWidget);

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    await tester.tap(find.text('Chats').last);
    await tester.pump();
    expect(find.text('Sign in to see chats'), findsOneWidget);
  });

  testWidgets('university logo uses a fixed-size monogram fallback', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UniversityLogo(
            name: 'Makerere University',
            abbreviation: 'MAK',
            size: 40,
          ),
        ),
      ),
    );

    expect(find.text('MAK'), findsOneWidget);
    expect(tester.getSize(find.byType(UniversityLogo)), const Size(40, 40));
  });

  testWidgets('broken university logo falls back without layout changes', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UniversityLogo(
            name: 'Example University',
            abbreviation: 'EXU',
            logoPath: 'missing/example-university.png',
            hasLogo: true,
            size: 40,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('EXU'), findsOneWidget);
    expect(tester.getSize(find.byType(UniversityLogo)), const Size(40, 40));
  });

  testWidgets('an institution absent from the directory can still be entered', (
    WidgetTester tester,
  ) async {
    var selectedName = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UniversityPicker(
            institutions: const [],
            onChanged: (value) => selectedName = value,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'North Ridge Institute');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this name'));
    await tester.pump();

    expect(selectedName, 'North Ridge Institute');
  });

  testWidgets('catalog suggestions show university logo and location', (
    WidgetTester tester,
  ) async {
    var selectedName = '';
    const university = UniversityEntry(
      slug: 'seeta-university',
      name: 'SEETA University',
      abbreviation: 'SU',
      domain: 'su.ac.ug',
      city: 'Mbalala',
      district: 'Mukono',
      logoPath: null,
      hasLogo: false,
      latitude: null,
      longitude: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UniversityPicker(
            institutions: [university],
            onChanged: (value) => selectedName = value,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'SEETA');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('SEETA University'), findsOneWidget);
    expect(find.text('Mbalala, Mukono'), findsOneWidget);
    expect(find.text('SU'), findsOneWidget);
    await tester.tap(find.text('SEETA University').last);
    await tester.pump();
    expect(selectedName, 'SEETA University');
  });
}
