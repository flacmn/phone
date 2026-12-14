// Run before every test file: Home's covers stand still (they drift on their own in the app, which pumpAndSettle
// would wait on for ever); test/home_drift_test.dart turns the drift on to test it.
import 'dart:async';

import 'package:flacmn/app/screens.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  homeShelfDrifts = false;
  await testMain();
}
