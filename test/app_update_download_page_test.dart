import 'package:campy/pages/app_update_download_page.dart';
import 'package:campy/services/app_update_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('campy/native');
  final calls = <String>[];
  var failNextProgress = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    failNextProgress = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'startApkDownload':
              return 17;
            case 'getApkDownloadProgress':
              if (failNextProgress) {
                failNextProgress = false;
                throw PlatformException(code: 'download_status_failed');
              }
              return {
                'status': 'successful',
                'downloadedBytes': 1024,
                'totalBytes': 1024,
                'reason': 0,
              };
            case 'installApkUpdate':
              return true;
            case 'cancelApkDownload':
              return null;
            default:
              throw MissingPluginException('Unexpected method ${call.method}');
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('waits for the complete download before offering installation', (
    WidgetTester tester,
  ) async {
    const info = AppUpdateInfo(
      updateAvailable: true,
      latestVersion: '1.0.2',
      latestBuildNumber: 20,
      currentVersion: '1.0.1',
      currentBuildNumber: 19,
    );

    await tester.pumpWidget(
      const MaterialApp(home: AppUpdateDownloadPage(info: info)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Download complete'), findsOneWidget);
    expect(find.text('Install update'), findsOneWidget);
    expect(calls, contains('startApkDownload'));
    expect(calls, contains('getApkDownloadProgress'));
    expect(calls, isNot(contains('installApkUpdate')));

    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();

    expect(calls, contains('installApkUpdate'));
  });

  testWidgets('retry cancels a download whose status could not be read', (
    WidgetTester tester,
  ) async {
    failNextProgress = true;
    const info = AppUpdateInfo(
      updateAvailable: true,
      latestVersion: '1.0.2',
      latestBuildNumber: 20,
      currentVersion: '1.0.1',
      currentBuildNumber: 19,
    );

    await tester.pumpWidget(
      const MaterialApp(home: AppUpdateDownloadPage(info: info)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Retry download'), findsOneWidget);
    expect(find.text('Cancel download'), findsOneWidget);
    await tester.tap(find.text('Retry download'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.text('Download complete'), findsOneWidget);
    expect(
      calls.indexOf('cancelApkDownload'),
      lessThan(calls.lastIndexOf('startApkDownload')),
    );
  });
}
