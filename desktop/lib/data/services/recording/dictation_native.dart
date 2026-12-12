import 'package:veles_desktop/data/models/dictation_settings.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

class DictationNative {
  const DictationNative();
  Future<DictationSettings> read() async => DictationSettings.decode(
    await audioChannel.invokeMethod<Object?>('dictationSettings'),
  );
  Future<DictationSettings> setEnabled(bool enabled) async =>
      DictationSettings.decode(
        await audioChannel.invokeMethod<Object?>('setDictationEnabled', {
          'enabled': enabled,
        }),
      );
  Future<DictationSettings> resetShortcut() async => DictationSettings.decode(
    await audioChannel.invokeMethod<Object?>('resetDictationShortcut'),
  );
  Future<DictationSettings> requestInput() async => DictationSettings.decode(
    await audioChannel.invokeMethod<Object?>('requestDictationInput'),
  );
  Future<DictationSettings> requestMicrophone() async =>
      DictationSettings.decode(
        await audioChannel.invokeMethod<Object?>('requestDictationMicrophone'),
      );
}
