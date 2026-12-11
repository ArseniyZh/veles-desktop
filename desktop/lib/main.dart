import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show SelectableText;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recordings_page.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/model_setup/model_setup_controller.dart';
import 'package:veles_desktop/ui/features/model_setup/model_setup_page.dart';
import 'package:veles_desktop/ui/features/startup/startup_failure.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final PackageInfo package = await PackageInfo.fromPlatform();
    final LocalDataStore store = await LocalDataStore.open(
      paths: await DataPaths.application(),
      appVersion: '${package.version}+${package.buildNumber}',
    );
    final RecordingController controller = RecordingController(
      RecordingsRepository(store),
    );
    final ModelSetupController setup = ModelSetupController(
      onReady: controller.initialize,
    );
    runApp(
      VelesApp(
        home: ModelSetupPage(
          controller: setup,
          child: RecordingsPage(controller: controller),
        ),
      ),
    );
    unawaited(setup.initialize());
  } catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Veles',
        context: ErrorDescription('при открытии локального хранилища'),
      ),
    );
    runApp(
      VelesApp(
        home: Builder(
          builder: (BuildContext context) => Padding(
            padding: EdgeInsets.all(VelesMetrics.of(context).pagePadding),
            child: SelectableText(startupFailureMessage(error)),
          ),
        ),
      ),
    );
  }
}
