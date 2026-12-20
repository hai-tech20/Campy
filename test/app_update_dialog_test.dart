import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campy/services/app_update_service.dart';
import 'package:campy/widgets/app_update_dialog.dart';

void main() {
  testWidgets('update dialog text and action stay readable in dark mode', (
    WidgetTester tester,
  ) async {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFF36B21),
        brightness: Brightness.dark,
      ),
    );
    const info = AppUpdateInfo(
      updateAvailable: true,
      latestVersion: '1.0.1',
      latestBuildNumber: 19,
      currentVersion: '1.0.1',
      currentBuildNumber: 1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAppUpdateDialog(context, info),
              child: const Text('Open update'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open update'));
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text('Update available'));
    expect(title.style?.color, theme.colorScheme.onSurface);

    expect(find.text('Download update'), findsOneWidget);
  });
}
