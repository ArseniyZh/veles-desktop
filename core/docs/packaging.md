# Самостоятельная поставка Core

Команды ниже выполняются из `core/`. Из корня монорепозитория сборка доступна
через `make core-bundle`; результат остаётся в `core/tmp/bundle/VelesCore.app`.

`make bundle` на macOS Apple Silicon собирает `tmp/bundle/VelesCore.app`:

- `Contents/MacOS/veles-core` — Rust release-бинарник;
- `Contents/Frameworks/libonnxruntime.dylib` — нативный CPU runtime;
- `Contents/Frameworks/libsherpa-onnx-c-api.dylib` — диаризация без TTS;
- `Contents/Resources/gigaam_v3.onnx` — малый граф подготовки сигнала;
- manifest, SHA-256 ресурсов и тексты лицензий.

Python, виртуальное окружение и обученные веса не включаются. Веса GigaAM, Pyannote, TitaNet и Whisper
остаются во внешнем каталоге. Helper запускается без checkout и установленного Rust.
Минимальная ОС — macOS 14, архитектура arm64. Этот target не собирает другие
готовые дистрибутивы.

## Воспроизводимые зависимости

`rust-toolchain.toml` фиксирует компилятор, `Cargo.lock` — crates. Скрипт
`scripts/native-runtime.sh` получает ONNX Runtime версии из `packaging/onnxruntime.version`.
URL архивов, SHA-256 и пути извлекаемых библиотек закреплены в `packaging/native-runtime.tsv`.
Архив wheel используется только как контейнер нативной библиотеки и лицензий:
Python-пакет не устанавливается. Поддержаны macOS arm64 и Linux x86_64/aarch64.

При запуске библиотека ищется рядом с бинарником, в `../Frameworks`, либо в
`runtime/native` текущего рабочего каталога. Явный `ORT_DYLIB_PATH` имеет приоритет.
В поставке не зашиты абсолютные пути checkout. Малый граф предобработки включён в
бинарник; отдельная копия и `runtime-assets.sha256` позволяют проверять содержимое
приложения. Граф перенесён из onnx-asr 0.12.0 с MIT-лицензией.

Сборка собирает тексты лицензий реально достижимых зависимостей Cargo для текущей
платформы, включая build-зависимости, а также лицензии Rust и ONNX Runtime.
Отсутствие текста лицензии останавливает упаковку. Предыдущий helper заменяется
только после успешной сборки нового.

`bundle-manifest.json` сохраняет `core_version`, `protocol_version`, `architecture`,
`minimum_macos` и добавляет `runtime_kind=rust`, `rust_version`,
`onnx_runtime_version`, `lock_sha256` от Cargo.lock.

## Проверки

```bash
make bundle
VELES_CORE_BUNDLE="$(cd tmp/bundle/VelesCore.app/Contents/MacOS && pwd -P)/veles-core" \
  cargo test --locked --test bundle standalone_bundle_has_no_python_weights_or_checkout_dependency -- --ignored
```

Для реального распознавания выполните `make prepare-models` и задайте
`VELES_STT_TEST_AUDIO`, затем выполните `cargo test --locked --test bundle -- --ignored`.
Тест запускает helper из временного каталога с минимальным окружением и автоматически
определяет кеш модели без `model_path` в конфигурации.
Это проверка helper до встраивания в sandboxed Desktop; она не заменяет проверку
вызова из самого Desktop.

Target компонента собирает самостоятельный Core helper. Общий DMG собирается
командой `make bundle` из корня монорепозитория: оба компонента определяются
одним Git SHA, helper встраивается в Desktop, приложение подписывается и проверяется.
Подробности — в [общей инструкции сборки](../../docs/release.md).
Сборка подготавливает модели во внешнем кеше, но не копирует веса в helper.

`check-models` проверяет весь обязательный комплект без скачивания и возвращает
JSON готовности. `prepare-models --output-format json --progress-path <path>`
публикует байтовый прогресс в атомарном JSON-файле; обычный `prepare-models`
сохраняет текстовый вывод. Контракт первоначальной установки описан в
[документации Desktop](../../desktop/docs/model-setup.md).
Desktop использует встроенный CLI для подготовки моделей, расшифровки
и [потоковой диктовки](../../desktop/docs/dictation.md). Его sandbox,
подготовка аудио, хранение результата и проверки описаны в
[контракте Desktop](../../desktop/docs/transcription.md).

`scripts/diarization-runtime.sh` закрепляет macOS arm64 no-TTS библиотеку sherpa-onnx
2.0.4 и SHA-256 архива. Её ссылка на ORT заменяется на `@loader_path/libonnxruntime.dylib`,
поэтому второй ONNX Runtime не поставляется. `SHERPA_ONNX_DYLIB_PATH` позволяет явно
выбрать библиотеку при разработке. Автоматическая подготовка sherpa поддерживается для
macOS arm64; для других платформ Core требуется самостоятельно подготовленный C API.
