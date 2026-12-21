import 'package:flutter/material.dart';

import 'campy_app.dart';
import 'services/push_service.dart';
import 'services/supabase_config.dart';
import 'services/events_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = await initializeCampySupabase();
  if (client != null) {
    campyPaymentGateway = NylonPayGateway(client);
  }
  // Native push is set up before the first frame so a notification tap that
  // launches the app is delivered to the shell as soon as it is listening.
  // Every call is guarded, so a build without Firebase still starts normally.
  await CampyPush.initialize();
  runApp(CampyApplication(client: client));
}
