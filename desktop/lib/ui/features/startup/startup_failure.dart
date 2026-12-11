import 'package:veles_desktop/data/services/storage/storage_exception.dart';

/// Сообщение стартового экрана не включает пути, содержимое файлов и текст исключения.
String startupFailureMessage(Object failure) => switch (failure) {
  StorageException(failure: StorageFailure.alreadyOpen) => 'Локальные данные уже открыты. Закройте другую копию Veles и повторите запуск.',
  StorageException(failure: StorageFailure.invalidData) =>
    'Локальные данные недоступны или повреждены. Исходные файлы сохранены.',
  _ => 'Не удалось открыть локальные данные. Исходные файлы сохранены.',
};
