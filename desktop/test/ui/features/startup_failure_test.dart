import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';
import 'package:veles_desktop/ui/features/startup/startup_failure.dart';

void main() {
  test('startup messages hide technical details for every failure kind', () {
    for (final Object failure in [
      for (final StorageFailure kind in StorageFailure.values)
        StorageException(kind, 'private-path: secret'),
      const FileSystemException('private-path: secret'),
      const FormatException('private-path: secret'),
      StateError('private-path: secret'),
    ]) {
      final String message = startupFailureMessage(failure);
      expect(message, isNot(contains('private-path')));
      expect(message, isNot(contains('secret')));
    }
  });

  test('an already open store explains how to retry', () {
    expect(
      startupFailureMessage(
        const StorageException(StorageFailure.alreadyOpen, 'technical'),
      ),
      contains('Закройте другую копию Veles'),
    );
  });
}
