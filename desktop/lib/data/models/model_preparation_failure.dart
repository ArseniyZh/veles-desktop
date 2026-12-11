enum ModelPreparationFailure {
  network(
    'network',
    'Не удалось подключиться к серверу моделей. Проверьте интернет-соединение и повторите попытку.',
  ),
  timeout('timeout', 'Сервер моделей не ответил вовремя. Повторите попытку.'),
  diskFull(
    'disk_full',
    'На диске недостаточно свободного места для моделей. Освободите место и повторите загрузку.',
  ),
  permissionDenied(
    'permission_denied',
    'Нет доступа к папке моделей. Проверьте права доступа и повторите попытку.',
  ),
  serverUnavailable(
    'server_unavailable',
    'Сервер моделей временно недоступен. Попробуйте позже.',
  ),
  accessDenied(
    'access_denied',
    'Источник моделей отклонил загрузку. Попробуйте позже.',
  ),
  notFound(
    'not_found',
    'Нужный файл модели недоступен у источника. Попробуйте позже или обновите Veles.',
  ),
  rateLimited(
    'rate_limited',
    'Источник временно ограничил число загрузок. Подождите немного и повторите попытку.',
  ),
  integrity(
    'integrity',
    'Скачанный файл модели повреждён или загружен не полностью. Повторите загрузку.',
  ),
  cancelled(
    'cancelled',
    'Подготовка моделей отменена. Её можно запустить снова.',
  ),
  invalidResponse(
    'invalid_response',
    'Приложение не смогло проверить результат подготовки моделей. Повторите попытку.',
  ),
  installation(
    'installation',
    'В Veles отсутствуют необходимые компоненты. Установите приложение заново.',
  ),
  unknown(
    'unknown',
    'Во время подготовки моделей произошла непредвиденная ошибка. Повторите попытку.',
  );

  const ModelPreparationFailure(this.code, this.message);
  final String code;
  final String message;

  static ModelPreparationFailure fromCode(String code) {
    return values
            .where(
              (ModelPreparationFailure item) => 'models_${item.code}' == code,
            )
            .firstOrNull ??
        unknown;
  }
}
