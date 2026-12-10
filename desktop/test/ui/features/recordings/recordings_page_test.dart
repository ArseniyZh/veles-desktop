import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recordings_page.dart';

void main() {
  testWidgets(
    'A large library builds only visible cards and does not add a footer player',
    (WidgetTester tester) async {
      late Directory root;
      late LocalDataStore store;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('veles-player-list-');
        store = await LocalDataStore.open(
          paths: DataPaths(root),
          appVersion: 'test',
        );
      });
      final RecordingController controller = RecordingController(
        RecordingsRepository(store),
      );
      controller.recordings = List<AudioRecording>.generate(
        1000,
        (int index) => AudioRecording(
          id: 'item-$index',
          createdAt: DateTime.utc(2026).add(Duration(minutes: index)),
          durationMs: 120000,
          status: RecordingStatus.ready,
          microphoneName: 'Mic',
        ),
      );
      try {
        await tester.pumpWidget(
          VelesApp(home: RecordingsPage(controller: controller)),
        );
        expect(find.byType(RecordingCard).evaluate().length, lessThan(20));
        expect(find.text(controller.recordings.last.title), findsNothing);
        expect(find.bySemanticsLabel('Воспроизвести'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        controller.dispose();
        await tester.runAsync(() async {
          await store.close();
          await root.delete(recursive: true);
        });
      }
    },
  );
}
