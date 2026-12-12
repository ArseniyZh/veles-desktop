# Сборка и выпуск Veles

Команды выполняются из корня монорепозитория. Поддерживается macOS Apple Silicon,
минимальная ОС приложения — macOS 14. Нужны Flutter из `desktop/pubspec.yaml`,
полный Xcode и Rust из `core/rust-toolchain.toml`.

## Контракт поставки

`release/release.json` содержит версию формата отчёта, Core, протокола,
архитектуру, минимальную ОС и запрет включения обученных весов.
Версия приложения берётся из `desktop/pubspec.yaml`, Core — из `core/Cargo.toml`.
Сборщик сверяет контракт с manifest готового helper.

Оба компонента определяются одним Git SHA монорепозитория.
Core всегда собирается из `core/` текущего checkout. Параметров выбора другого
каталога или готового helper нет.

## Сборка

```bash
make bundle
```

1. Сборщик фиксирует SHA, признак незакоммиченных изменений и отпечаток всего checkout.
2. `make -C core bundle` собирает Rust helper, ONNX Runtime, ресурсы и лицензии;
   скачивает и проверяет стандартный комплект STT и диаризации в пользовательском кеше вне приложения.
3. Из `desktop/` выполняются установка зависимостей по lock-файлу и Flutter release-сборка.
4. В `Veles.app/Contents/Helpers/VelesCore.app` добавляется Core; лицензии и отчёт
   сохраняются в `Contents/Resources`.
5. Проверяется состав приложения, подписываются вложенный код и основной bundle.
6. Создаётся DMG; до публикации выполняется полный E2E и повторная проверка исходников.

Изменение SHA или исходников во время сборки останавливает публикацию результата.
Учитываются staged, unstaged и неотслеживаемые файлы во всём монорепозитории,
включая общий сборщик. Игнорируемые сборки, логи и кеши отпечаток не меняют.

В `build/distribution/` появляются `Veles.app`,
`Veles-<version>-macos-arm64-development.dmg`, `.dmg.sha256`,
JSON-отчёт и каталог `.e2e/` рядом с DMG.
Core-артефакты остаются в `core/tmp/bundle/`, Flutter-артефакты — в `desktop/build/`.
Команда `make core-bundle` собирает только Core, а `make -C desktop bundle`
делегирует общую сборку корневому Makefile.

## Подпись

На другом Mac приложение сначала проверяет модели в кеше собственного контейнера.
При необходимости показывает [экран подготовки](../desktop/docs/model-setup.md)
с явной кнопкой скачивания и прогрессом. Кеш сборщика в DMG не переносится.

Для устойчивой идентичности локальных сборок используйте:

```bash
make local-signing
make local-signing-access
```

Ключ хранится в Keychain, а отпечаток — в игнорируемом
`desktop/macos/Runner/Configs/Signing.local.xcconfig`.
Существующий сертификат переиспользуется; его не следует пересоздавать между сборками.
При отсутствии настройки локальный DMG получает ad-hoc подпись.
Самоподписанная и ad-hoc подписи не включают Hardened Runtime: без Apple Team ID
он несовместим с проверкой вложенных библиотек. Sandbox сохраняется.
Подробности: [локальная подпись Desktop](../desktop/docs/local-signing.md).

Для публичного распространения после коммита всех исходников:

```bash
export VELES_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export VELES_NOTARY_PROFILE='veles-notary'
make release
```

Release требует чистый монорепозиторий, Developer ID и профиль notarytool в Keychain.
Команда подписывает приложение с Hardened Runtime, нотарифицирует приложение и DMG
и прикрепляет tickets. У release-DMG нет суффикса `-development`.
Коммиты, push, настройка сертификатов и публикация на GitHub автоматически не выполняются.

## Отчёт

`Contents/Resources/release-report.json` имеет `format_version=2` и содержит:

- `source_revision`, `source_dirty`, `source_fingerprint` — общее состояние исходников;
- `app_version`, `distribution`, версии Flutter и Xcode;
- `core_lock_sha256` и `desktop_lock_sha256`;
- контракт поставки и `packaged_core` с manifest встроенного Rust helper.

Manifest Core дополнительно содержит версию Rust, ONNX Runtime и SHA-256 Cargo.lock.
Рабочие конфиги, токены, пользовательские данные и обученные веса в приложение
не добавляются. Малый ONNX-граф подготовки сигнала разрешён по закреплённому SHA-256.

## Проверки

```bash
make check
make release-check APP_PATH=build/distribution/Veles.app
make signing-check APP_PATH=build/distribution/Veles.app
make release-tools-test APP_PATH=build/distribution/Veles.app
make e2e DMG_PATH='build/distribution/Veles-<version>-macos-arm64-development.dmg'
```

В команде `make e2e` замените `<version>` версией созданного DMG
из `build/distribution/`. Остальные команды выполняются без этой подстановки.
`signing-check` рассчитан на постоянную подпись, не ad-hoc.
E2E требует активную GUI-сессию и отсутствия других экземпляров Veles.
Образ монтируется только для чтения; приложение запускается из него, копируется
во временный каталог установки с пробелами, образ отключается, копия запускается дважды.
Каждый обычный запуск без дополнительных аргументов проверяет живой процесс,
политику активации `.regular`, основное окно на нормальном уровне и штатное закрытие.
Запись с устройств при этом не включается, пользовательские данные не удаляются.
Проверка окон учитывает другие Spaces и не перехватывает фокус.

stdout/stderr сначала пишутся в системный временный каталог, затем сохраняются в отчёте: Launch Services
отказывает при перенаправлении в защищённый Desktop. При отказе теста его процесс
закрывается, старый маркер успеха удаляется. Неуспешная очистка считается ошибкой.

Отдельный прогон реального STT выполняется из `core/`:

```bash
# Из core/; подготовьте стандартную модель и свой тестовый WAV.
make prepare-models
VELES_CORE_BUNDLE="$(cd tmp/bundle/VelesCore.app/Contents/MacOS && pwd -P)/veles-core" \
VELES_STT_TEST_AUDIO="$(cd tmp && pwd -P)/recording.wav" \
cargo test --locked --test bundle -- --ignored
```

Тестовый WAV исключён из Git. Модель готовится по [инструкции STT](../core/docs/stt.md)
в пользовательском кеше. Тест запускает helper из отдельного временного каталога
с минимальным окружением и конфигурацией без `model_path`.

Проверки запуска DMG не заменяют реальный вызов STT из sandbox Desktop.
Для подписанного встроенного helper выполните из `desktop/`:

```bash
# Из desktop/: подготовьте tmp/test-speech.wav.
# Полная сборка в build/distribution/ корня репозитория уже должна существовать.
VELES_STT_TEST_AUDIO="$(pwd -P)/tmp/test-speech.wav" \
bash scripts/test-sandbox-transcription.sh \
  "$(cd ../build/distribution && pwd -P)/Veles.app"
```

Тест использует отдельный контейнер и кеш модели, не меняет библиотеку Veles.
Необязательный `VELES_STT_TEST_MODELS_SOURCE` клонирует существующий кеш моделей
в тестовый контейнер. Без готового кеша модель загружается по сети.
Полный UI-сценарий и ограничения — в [контракте расшифровки](../desktop/docs/transcription.md).
Запись с реальных устройств, TCC и приёмка на другом Mac проверяются отдельно.
Команды сборки, подписи и нотарификации запускаются вручную;
GitHub Actions и автоматическая публикация не настроены.
