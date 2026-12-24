import 'dart:async';

import 'package:flutter/material.dart';

import 'campy_app.dart';
import 'services/push_service.dart';
import 'services/supabase_config.dart';
import 'services/events_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = await initializeCampySupabase();
  if (client != null) {
    campyPaymentGateway = ObPayGateway(client);
  }
  // Render the app immediately so offline launches never hang on the splash
  // screen while Firebase/FCM waits on the network. Push initializes in the
  // background and buffers any launch notification tap until CampyHome binds
  // `CampyPush.onOpenPath`.
  runApp(CampyApplication(client: client));
  unawaited(CampyPush.initialize());
}
