import 'package:veles_desktop/data/models/model_preparation.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

class ModelPreparationNative {
  const ModelPreparationNative();
  Future<void> openSource(Uri source) => audioChannel.invokeMethod<void>(
    'openModelSource',
    {'url': source.toString()},
  );
  Future<ModelPreparation> check() async => ModelPreparation.decode(
    await audioChannel.invokeMethod<Object?>('checkModels'),
  );
  Future<ModelPreparation> prepare() async => ModelPreparation.decode(
    await audioChannel.invokeMethod<Object?>('prepareModels'),
  );
  Future<ModelPreparation?> progress() async {
    final Object? value = await audioChannel.invokeMethod<Object?>(
      'modelPreparationProgress',
    );
    return value == null ? null : ModelPreparation.decode(value);
  }

  Future<void> cancel() =>
      audioChannel.invokeMethod<void>('cancelModelPreparation');
}
