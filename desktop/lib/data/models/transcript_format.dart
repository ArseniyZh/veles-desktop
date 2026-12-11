import 'dart:convert';

import 'package:veles_desktop/data/models/recording_file_name.dart';

enum TranscriptFormat {
  plain(' — текст', '.rename-plain-transcript'),
  speakers('', '.rename-transcript');

  const TranscriptFormat(this.fileSuffix, this.renameTemporaryName);
  final String fileSuffix;
  final String renameTemporaryName;

  String fileName(String title) {
    final String suffix = '$fileSuffix.txt';
    if (utf8.encode('$title$suffix').length <= RecordingFileName.maximumBytes) {
      return '$title$suffix';
    }
    // Сокращённое имя делаем короче основного TXT, чтобы они не совпали,
    // даже если название записи уже оканчивается суффиксом обычного текста.
    final int titleByteBudget =
        utf8.encode('$title.txt').length - 1 - utf8.encode('…$suffix').length;
    final StringBuffer shortened = StringBuffer();
    int bytes = 0;
    for (final int rune in title.runes) {
      final String character = String.fromCharCode(rune);
      bytes += utf8.encode(character).length;
      if (bytes > titleByteBudget) break;
      shortened.write(character);
    }
    return '$shortened…$suffix';
  }
}
