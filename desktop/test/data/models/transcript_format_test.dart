import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';

void main() {
  test(
    'keeps existing structured names and gives plain text a separate suffix',
    () {
      expect(TranscriptFormat.speakers.fileName('Встреча'), 'Встреча.txt');
      expect(TranscriptFormat.plain.fileName('Встреча'), 'Встреча — текст.txt');
    },
  );

  for (final String title in [
    'a' * 251,
    'я' * 125,
    '😀' * 62,
    '${'a' * 233}… — текст',
  ]) {
    test(
      'exports a maximum length recording title without cutting a Unicode scalar: $title',
      () {
        expect(RecordingFileName.valid('$title.wav'), isTrue);
        final String plain = TranscriptFormat.plain.fileName(title);
        expect(
          utf8.encode(plain).length,
          lessThanOrEqualTo(RecordingFileName.maximumBytes),
        );
        expect(plain, endsWith('… — текст.txt'));
        expect(plain, isNot(TranscriptFormat.speakers.fileName(title)));
        expect(utf8.decode(utf8.encode(plain)), plain);
      },
    );
  }
}
