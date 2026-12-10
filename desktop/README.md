# Veles Desktop

Фоновая утилита macOS на Flutter и Swift: запись системного звука и микрофона,
библиотека с плеером, локальная SQLite и переносимые резервные копии.
Core упакован вместе с Desktop, но расшифровка и агенты к интерфейсу не подключены.

Требования, установка зависимостей и общие команды — в [корневом README](../README.md).
Команды ниже выполняются из `desktop/`; пути к исходникам отсчитываются от него.

## Запуск

```bash
make install
make local-signing
make local-signing-access
make dev
```

Настройка подписи выполняется один раз на Mac. Сертификат и ключ остаются в Keychain,
локальный отпечаток исключён из Git. [Подробности подписи и TCC](docs/local-signing.md).

`make dev` открывает библиотеку через Launch Services, подключает Flutter attach
и hot reload. После `q` или ошибки подключения скрипт штатно закрывает собственный
экземпляр приложения. Для записи через строку меню и запуска без отладчика:

```bash
flutter build macos --debug
open build/macos/Build/Products/Debug/Veles.app
```

Обычный запуск открывает основное окно. Veles отображается в Dock и Cmd+Tab;
нажатие на значок в Dock восстанавливает скрытое или свёрнутое окно.
Закрытие окна скрывает его; запись и хранение продолжают работать
до завершения приложения через меню.
Рабочий Core, Docker и отдельный сервер БД для Desktop не нужны.

## Устройство

| Каталог | Назначение |
| --- | --- |
| `lib/main.dart`, `lib/app/` | Открытие хранилища и сборка Flutter UI |
| `lib/data/models/`, `lib/data/repositories/` | Данные записей и доступ к ним |
| `lib/data/services/` | Платформенный транспорт, аудио и хранение |
| `lib/ui/core/` | Общие компоненты, тема и метрики |
| `lib/ui/features/recordings/` | Контроллеры записи, плеера и экран библиотеки |
| `lib/catalog/` | Каталог компонентов без пользовательского хранилища |
| `macos/Runner/Recording/` | Нативные захват, запись, воспроизведение и waveform |
| `test/`, `drift_schemas/` | Тесты и выпущенные снимки схемы SQLite |
| `assets/` | UI-ресурсы и варианты плотности |

## Проверки

```bash
make check
```

Команда проверяет форматирование, Flutter analyze, Dart-тесты и нативные
аудиотесты с синтетическими данными. Она не включает запись с устройств.
Отдельные проверки доступны через `make format-check`, `make analyze`,
`make test` и `make native-test`.

Каталог компонентов запускается отдельно:

```bash
flutter run -d macos -t lib/catalog/main.dart
```

Общий установщик собирается корневым `make bundle`; из этого каталога
`make bundle` делегирует ему. Результат — `../build/distribution/`.
[Сборка, подпись, отчёт и E2E](../docs/release.md).

## Документация

- [Архитектура и владение ресурсами](docs/architecture.md).
- [UI и тема](docs/ui-foundation.md), [ресурсы](assets/README.md).
- [Запись аудио](docs/audio-recording.md), [проигрыватель](docs/recording-player.md).
- [Хранение, миграции SQLite и резервные копии](docs/local-data.md).
- [Правила работы](AGENTS.md).

Лицензия — [Apache License 2.0](LICENSE).
