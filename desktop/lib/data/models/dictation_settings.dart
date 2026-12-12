class DictationSettings {
  const DictationSettings({
    required this.enabled,
    required this.shortcut,
    required this.registered,
    required this.inputGranted,
    required this.microphoneGranted,
  });
  final bool enabled;
  final String shortcut;
  final bool registered;
  final bool inputGranted;
  final bool microphoneGranted;

  factory DictationSettings.decode(Object? value) {
    if (value
        case {
          'enabled': final bool enabled,
          'shortcut': final String shortcut,
          'registered': final bool registered,
          'inputGranted': final bool inputGranted,
          'microphoneGranted': final bool microphoneGranted,
        }
        when shortcut.isNotEmpty && shortcut.length <= 128) {
      return DictationSettings(
        enabled: enabled,
        shortcut: shortcut,
        registered: registered,
        inputGranted: inputGranted,
        microphoneGranted: microphoneGranted,
      );
    }
    throw const FormatException('Некорректные настройки голосового ввода.');
  }

  @override
  bool operator ==(Object other) =>
      other is DictationSettings &&
      enabled == other.enabled &&
      shortcut == other.shortcut &&
      registered == other.registered &&
      inputGranted == other.inputGranted &&
      microphoneGranted == other.microphoneGranted;
  @override
  int get hashCode => Object.hash(
    enabled,
    shortcut,
    registered,
    inputGranted,
    microphoneGranted,
  );
}
