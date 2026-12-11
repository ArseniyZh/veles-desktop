import 'dart:convert';

import 'package:path/path.dart' as p;

abstract final class RecordingFileName {
  static const defaultTitle = 'Без названия';
  static const defaultWav = '$defaultTitle.wav';
  static const legacy = 'recording.m4a';
  static const maximumBytes = 255;
  static const extensions = {'.wav', '.mp3', '.m4a', '.aac', '.flac'};
  static final _forbidden = RegExp(r'[\\/:\x00-\x1f\x7f]');

  static String title(String fileName) =>
      fileName == legacy ? defaultTitle : p.basenameWithoutExtension(fileName);

  static String _base(String value, String extension) {
    final String trimmed = value.trim();
    return trimmed.toLowerCase().endsWith(extension)
        ? trimmed.substring(0, trimmed.length - extension.length).trim()
        : trimmed;
  }

  static String? errorFor(String value, String extension) {
    final String name = _base(value, extension);
    if (name.isEmpty) return 'Введите название записи.';
    if (name.startsWith('.') || _forbidden.hasMatch(value)) {
      return 'Название не должно начинаться с точки или содержать слеши, двоеточия и управляющие символы.';
    }
    if (utf8.encode('$name$extension').length > maximumBytes) {
      return 'Слишком длинное название записи.';
    }
    return null;
  }

  static String renamed(String current, String value) {
    final String extension = p.extension(current).toLowerCase();
    final String? error = errorFor(value, extension);
    if (!extensions.contains(extension) || error != null) {
      throw FormatException(error ?? 'Неподдерживаемый формат записи.');
    }
    return '${_base(value, extension)}$extension';
  }

  static bool valid(String fileName) {
    final String extension = p.extension(fileName).toLowerCase();
    final String name = p.basenameWithoutExtension(fileName);
    return extensions.contains(extension) &&
        fileName == fileName.trim() &&
        p.basename(fileName) == fileName &&
        !name.startsWith('.') &&
        name.isNotEmpty &&
        !_forbidden.hasMatch(name) &&
        utf8.encode(fileName).length <= maximumBytes;
  }
}
