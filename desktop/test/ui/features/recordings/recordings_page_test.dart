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
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';

void main() {
  testWidgets('Day headings update at midnight and after resuming the app', (
    WidgetTester tester,
  ) async {
    late Directory root;
    late LocalDataStore store;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('veles-recording-days-');
      store = await LocalDataStore.open(
        paths: DataPaths(root),
        appVersion: 'test',
      );
    });
    final RecordingController controller = RecordingController(
      RecordingsRepository(store),
    );
    DateTime now = DateTime(2026, 1, 1, 23, 59, 59);
    controller.recordings = [
      AudioRecording(
        id: 'recording',
        createdAt: now,
        durationMs: 1000,
        status: RecordingStatus.ready,
        microphoneName: 'Mic',
      ),
    ];
    try {
      await tester.pumpWidget(
        VelesApp(
          home: RecordingsPage(controller: controller, now: () => now),
        ),
      );
      expect(find.text('Сегодня'), findsOneWidget);
      expect(find.text('1 запись'), findsOneWidget);
      now = DateTime(2026, 1, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Вчера'), findsOneWidget);
      expect(find.text('Сегодня'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      now = DateTime(2026, 1, 4);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('1 января 2026'), findsOneWidget);
      expect(find.text('Вчера'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      await tester.runAsync(() async {
        await store.close();
        await root.delete(recursive: true);
      });
    }
  });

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
        expect(
          find.text(RecordingDate.title(controller.recordings.last.createdAt)),
          findsOneWidget,
        );
        expect(
          find.text(RecordingDate.title(controller.recordings.first.createdAt)),
          findsNothing,
        );
        expect(find.bySemanticsLabel('Воспроизвести'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        await tester.runAsync(() async {
          await store.close();
          await root.delete(recursive: true);
        });
      }
    },
  );
}
