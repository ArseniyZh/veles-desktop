import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/model_preparation.dart';
import 'package:veles_desktop/data/models/model_download.dart';
import 'package:veles_desktop/data/models/model_preparation_failure.dart';
import 'package:veles_desktop/data/services/recording/model_preparation_native.dart';
import 'package:veles_desktop/ui/features/model_setup/model_setup_controller.dart';
import 'package:veles_desktop/ui/features/model_setup/model_setup_page.dart';

final List<ModelDownload> fixtureModels = [
  ModelDownload(
    kind: ModelKind.gigaam,
    bytes: 950000000,
    source: Uri.parse('https://huggingface.co/istupakov/gigaam-v3-onnx'),
  ),
  ModelDownload(
    kind: ModelKind.segmentation,
    bytes: 10000000,
    source: Uri.parse(
      'https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0',
    ),
  ),
  ModelDownload(
    kind: ModelKind.speakerEmbedding,
    bytes: 40000000,
    source: Uri.parse(
      'https://github.com/k2-fsa/sherpa-onnx/releases/tag/speaker-recongition-models',
    ),
  ),
];
final ModelPreparation requiredModels = ModelPreparation(
  phase: ModelPreparationPhase.required,
  completedBytes: 0,
  totalBytes: 1000000000,
  models: fixtureModels,
);
final ModelPreparation readyModels = ModelPreparation(
  phase: ModelPreparationPhase.ready,
  completedBytes: 1000000000,
  totalBytes: 1000000000,
  models: fixtureModels,
);
final ModelPreparation halfDownloaded = ModelPreparation(
  phase: ModelPreparationPhase.downloading,
  completedBytes: 500000000,
  totalBytes: 1000000000,
  models: fixtureModels,
);

class FakePreparation extends ModelPreparationNative {
  ModelPreparation checked = requiredModels;
  ModelPreparation? reported;
  Completer<ModelPreparation>? pending;
  Completer<ModelPreparation?>? pendingProgress;
  Object? failure;
  Object? cancellationFailure;
  int downloads = 0;
  int cancelled = 0;
  final List<Uri> openedSources = [];
  Object? sourceFailure;
  @override
  Future<void> openSource(Uri source) async {
    openedSources.add(source);
    if (sourceFailure case final Object failure) throw failure;
  }

  @override
  Future<ModelPreparation> check() async => checked;
  @override
  Future<ModelPreparation> prepare() async {
    downloads++;
    if (failure case final Object error) throw error;
    return pending?.future ?? readyModels;
  }

  @override
  Future<ModelPreparation?> progress() async =>
      pendingProgress?.future ?? reported;
  @override
  Future<void> cancel() async {
    cancelled++;
    if (cancellationFailure case final Object failure) throw failure;
  }
}

void main() {
  testWidgets('a failed cancellation preserves the progress failure', (
    tester,
  ) async {
    final native = FakePreparation()
      ..pending = Completer<ModelPreparation>()
      ..pendingProgress = Completer<ModelPreparation?>()
      ..cancellationFailure = PlatformException(
        code: 'models_permission_denied',
      );
    final controller = ModelSetupController(
      native: native,
      onReady: () async {},
    );
    addTearDown(controller.dispose);
    final work = controller.download();
    await tester.pump(const Duration(milliseconds: 210));
    native.pendingProgress!.completeError(
      const FormatException('invalid progress'),
    );
    await tester.pump();
    native.pending!.complete(readyModels);
    await work;
    expect(controller.error, ModelPreparationFailure.invalidResponse.message);
    expect(controller.complete, isFalse);
    expect(tester.takeException(), isA<PlatformException>());
  });
  test(
    'ready cache skips downloading and activates the application once',
    () async {
      final FakePreparation native = FakePreparation()..checked = readyModels;
      int opened = 0;
      final ModelSetupController controller = ModelSetupController(
        native: native,
        onReady: () async {
          opened++;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.download();
      expect(controller.complete, isTrue);
      expect(opened, 1);
      expect(native.downloads, 0);
    },
  );

  test(
    'failure keeps the gate closed and retry can finish preparation',
    () async {
      final FakePreparation native = FakePreparation()
        ..failure = PlatformException(
          code: 'models_network',
          message: 'Traceback: private technical details',
        );
      int opened = 0;
      final ModelSetupController controller = ModelSetupController(
        native: native,
        onReady: () async {
          opened++;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.download();
      expect(controller.error, ModelPreparationFailure.network.message);
      expect(controller.complete, isFalse);
      expect(opened, 0);
      native.failure = null;
      await controller.retry();
      expect(native.downloads, 2);
      expect(opened, 1);
      expect(controller.error, isNull);
    },
  );

  testWidgets(
    'first launch requires a click, shows byte progress and opens only on success',
    (WidgetTester tester) async {
      final FakePreparation native = FakePreparation()
        ..pending = Completer<ModelPreparation>()
        ..reported = halfDownloaded;
      int opened = 0;
      final ModelSetupController controller = ModelSetupController(
        native: native,
        onReady: () async {
          opened++;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(
        VelesApp(
          home: ModelSetupPage(
            controller: controller,
            child: const Text('Библиотека'),
          ),
        ),
      );
      expect(find.text('Добро пожаловать в Veles'), findsOneWidget);
      expect(native.downloads, 0);
      await tester.ensureVisible(find.text('Скачать модели'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Скачать модели'));
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump();
      expect(find.text('50% · 500 / 1000 МБ'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      await controller.download();
      expect(native.downloads, 1);
      expect(opened, 0);
      native.pending?.complete(readyModels);
      await tester.pumpAndSettle();
      expect(find.text('Библиотека'), findsOneWidget);
      expect(opened, 1);
    },
  );

  testWidgets('late progress does not replace the completed state', (
    WidgetTester tester,
  ) async {
    final FakePreparation native = FakePreparation()
      ..pending = Completer<ModelPreparation>()
      ..pendingProgress = Completer<ModelPreparation?>();
    final ModelSetupController controller = ModelSetupController(
      native: native,
      onReady: () async {},
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final Future<void> task = controller.download();
    await tester.pump(const Duration(milliseconds: 210));
    native.pending?.complete(readyModels);
    await task;
    native.pendingProgress?.complete(halfDownloaded);
    await tester.pump();
    expect(controller.complete, isTrue);
    expect(controller.snapshot?.phase, ModelPreparationPhase.ready);
  });

  testWidgets('startup content fits a narrow window with enlarged text', (
    WidgetTester tester,
  ) async {
    tester.view.reset();
    tester.view.physicalSize = const Size(420, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ModelSetupController controller = ModelSetupController(
      native: FakePreparation(),
      onReady: () async {},
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(
      VelesApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: ModelSetupPage(
            controller: controller,
            child: const SizedBox(),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Скачать модели'));
    expect(tester.takeException(), isNull);
  });

  test(
    'native payload validation rejects unknown phases and impossible progress',
    () {
      for (final Map<String, Object?> value in [
        {'phase': 'unknown', 'completedBytes': 0, 'totalBytes': 100},
        {'phase': 'ready', 'completedBytes': 99, 'totalBytes': 100},
        {'phase': 'required', 'completedBytes': -1, 'totalBytes': 100},
        {'phase': 'required', 'completedBytes': 0, 'totalBytes': 0},
      ]) {
        expect(() => ModelPreparation.decode(value), throwsFormatException);
      }
    },
  );
  testWidgets('catalog explains each model and source links use the Core URL', (
    WidgetTester tester,
  ) async {
    final FakePreparation native = FakePreparation();
    final ModelSetupController controller = ModelSetupController(
      native: native,
      onReady: () async {},
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(
      VelesApp(
        home: ModelSetupPage(controller: controller, child: const SizedBox()),
      ),
    );
    for (final String title in [
      'GigaAM v3',
      'Pyannote segmentation 3.0',
      'NVIDIA TitaNet Small',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.textContaining('Аудиозаписи не отправляются'), findsOneWidget);
    await tester.ensureVisible(find.text('Источник').first);
    await tester.tap(find.text('Источник').first);
    await tester.pump();
    expect(native.openedSources, [fixtureModels.first.source]);
    native.sourceFailure = PlatformException(
      code: 'browser',
      message: 'Traceback: hidden',
    );
    await controller.openSource(fixtureModels.first);
    expect(controller.error, isNull);
    expect(
      controller.sourceError,
      'Не удалось открыть источник модели в браузере.',
    );
    expect(controller.complete, isFalse);
  });

  test('known preparation errors use fixed messages and unknown details are hidden', () async {
    for (final ModelPreparationFailure kind in ModelPreparationFailure.values) {
      final FakePreparation native = FakePreparation()
        ..failure = PlatformException(
          code: 'models_${kind.code}',
          message: 'Traceback: private path and technical details',
        );
      final ModelSetupController controller = ModelSetupController(
        native: native,
        onReady: () async {},
      );
      await controller.initialize();
      await controller.download();
      expect(controller.error, kind.message);
      expect(controller.error, isNot(contains('Traceback')));
      controller.dispose();
    }
    expect(
      ModelPreparationFailure.fromCode('unexpected'),
      ModelPreparationFailure.unknown,
    );
  });

  test('model metadata rejects untrusted links and inconsistent sizes', () {
    final Map<String, Object?> data = {
      'id': 'gigaam-v3-e2e-rnnt',
      'bytes': 100,
      'sourceUrl': 'https://huggingface.co/istupakov/gigaam-v3-onnx',
    };
    final ModelDownload valid = ModelDownload.decode(data);
    expect(valid.bytes, 100);
    for (final String url in [
      'file:///tmp/model',
      'javascript:alert(1)',
      'https://example.com/model',
    ]) {
      expect(
        () => ModelDownload.decode({...data, 'sourceUrl': url}),
        throwsFormatException,
      );
    }
    expect(
      () => ModelPreparation.decode({
        'phase': 'required',
        'completedBytes': 0,
        'totalBytes': 101,
        'models': [data],
      }),
      throwsFormatException,
    );
  });
  testWidgets(
    'all setup content fits standard desktop windows without scrolling',
    (WidgetTester tester) async {
      final ModelSetupController controller = ModelSetupController(
        native: FakePreparation(),
        onReady: () async {},
      );
      addTearDown(controller.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await controller.initialize();
      tester.view.devicePixelRatio = 1;
      for (final Size size in [
        const Size(800, 600),
        const Size(800, 480),
        const Size(620, 520),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          VelesApp(
            home: ModelSetupPage(
              controller: controller,
              child: const SizedBox(),
            ),
          ),
        );
        await tester.pump();
        final ScrollableState scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable),
        );
        expect(
          scrollable.position.maxScrollExtent,
          0,
          reason: 'Everything must fit at $size',
        );
        expect(find.text('Скачать модели').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
  test('catalog byte totals cannot wrap around and pass validation', () {
    const int maximumInt = 9223372036854775807;
    final List<Map<String, Object?>> models = [
      {
        'id': 'gigaam-v3-e2e-rnnt',
        'bytes': maximumInt,
        'sourceUrl': 'https://huggingface.co/example/model',
      },
      {
        'id': 'pyannote-segmentation-3-0',
        'bytes': maximumInt,
        'sourceUrl': 'https://huggingface.co/example/model',
      },
      {
        'id': 'nemo-titanet-small',
        'bytes': 102,
        'sourceUrl': 'https://github.com/example/model',
      },
    ];
    expect(
      () => ModelPreparation.decode({
        'phase': 'required',
        'completedBytes': 0,
        'totalBytes': 100,
        'models': models,
      }),
      throwsFormatException,
    );
  });
}
