import 'dart:convert';

import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';

/// Журнал хранит выбранные экспорты до атомарной публикации основного JSON.
class TranscriptPublication {
  static const formatVersion = 1;
  TranscriptPublication(this.transcript, Set<TranscriptFormat> formats)
    : formats = Set<TranscriptFormat>.unmodifiable(formats) {
    if (formats.isEmpty) {
      throw const FormatException('Не выбран формат расшифровки.');
    }
    transcript.encode();
  }
  static const maximumBytes = RecordingTranscript.maximumBytes + 1024;
  final RecordingTranscript transcript;
  final Set<TranscriptFormat> formats;

  String encode() {
    final String encoded = jsonEncode({
      'version': formatVersion,
      'formats': [
        for (final TranscriptFormat format in TranscriptFormat.values)
          if (formats.contains(format)) format.name,
      ],
      'transcript': transcript.toMap(),
    });
    if (utf8.encode(encoded).length > maximumBytes) {
      throw const FormatException('Превышен размер журнала расшифровки.');
    }
    return encoded;
  }

  factory TranscriptPublication.decode(String source) {
    final Object? value = jsonDecode(source);
    if (value case {
      'version': formatVersion,
      'formats': final List<Object?> names,
      'transcript': final Object? result,
    }) {
      final Set<TranscriptFormat> formats = {};
      for (final Object? name in names) {
        final TranscriptFormat format = switch (name) {
          'plain' => TranscriptFormat.plain,
          'speakers' => TranscriptFormat.speakers,
          _ => throw const FormatException('Неизвестный формат расшифровки.'),
        };
        if (!formats.add(format)) {
          throw const FormatException('Повторяющийся формат расшифровки.');
        }
      }
      return TranscriptPublication(
        RecordingTranscript.fromMap(result),
        formats,
      );
    }
    // Завершаем и журнал, оставленный предыдущей версией приложения.
    return TranscriptPublication(RecordingTranscript.fromMap(value), {
      TranscriptFormat.speakers,
    });
  }
}
