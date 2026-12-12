# Veles Core

Компонент монорепозитория Veles. Команды этой инструкции выполняются из `core/`.
Из корня доступны `make core-check`, `make core-build` и `make core-bundle`;
остальные команды можно вызвать через `make -C core <команда>`.

Core предоставляет локальное распознавание речи и типизированный runtime.
Desktop отвечает за интерфейс, микрофон, системный звук, ввод текста и разрешения ОС.

Core написан на Rust. Он включает модульный runtime, фабрику подключений моделей,
защищённый служебный API и STT: обработка WAV и потоковая диктовка из PCM.
Основная модель — GigaAM-v3 E2E RNN-T через ONNX Runtime; адаптер whisper.cpp сохранён.
Веса лежат отдельно от Git и установщика. Стандартный комплект включает GigaAM
и модели диаризации; подготовка выполняется по закреплённым манифестам.
Произвольное управление компьютером и агентный цикл в публичный контракт не входят.
В установленном Veles Core запускается встроенным CLI helper; отдельный API не нужен.

## Требования и запуск

Нужен Rust из [rustup](https://rustup.rs/). Версия toolchain закреплена в
`rust-toolchain.toml`, зависимости — в `Cargo.lock`. Python не требуется.
Make-команды используют Bash и находят домашнюю установку rustup. Для прямых команд
Cargo после установки откройте новый терминал с настроенным `PATH`.
Полная поставка Veles поддерживается на macOS arm64; серверный API может
использовать отдельное Linux-окружение. Это не означает поддержку Desktop на других ОС.

```bash
make install
```

Создайте рабочий YAML из примера и задайте собственный случайный токен. Пример Bash
с OpenSSL не выводит токен и не перезаписывает существующий файл:

```bash
(
  umask 077
  set -o noclobber
  token="$(openssl rand -hex 32)" || exit 1
  sed "s/auth_token: null/auth_token: $token/" infra/env/config.yaml.example > infra/env/config.yaml
)
make config-check
make run
```

API по умолчанию слушает `127.0.0.1:8765`; остановка — Ctrl+C. Веса и ONNX Runtime
для служебного API не нужны. Для STT выполните `make native-runtime` и добавьте настройки из [инструкции STT](docs/stt.md).

## Команды

| Команда | Назначение |
| --- | --- |
| `make install` | Получить зависимости Cargo.lock, создать tmp |
| `make prepare-models` | Скачать и проверить стандартную модель во внешнем кеше |
| `make native-runtime` | Подготовить нативную ONNX-библиотеку без установки Python |
| `make config-check` | Проверить YAML |
| `make env` | Атомарно создать приватный ENV-снимок |
| `make run` | Обновить снимок и запустить API |
| `make transcribe AUDIO_FILE=tmp/recording.wav` | Распознать запись |
| `make stream-transcribe` | PCM stdin → NDJSON stdout |
| `make format` | rustfmt |
| `make lint` | Проверка форматирования и Clippy |
| `make typecheck` | cargo check всех targets |
| `make test` | Тесты без моделей и рабочей конфигурации |
| `make check` | Все проверки Rust |
| `make build` | Release-бинарник target/release/veles-core |
| `make bundle` | Самостоятельный macOS arm64 helper |
| `make licenses` | Тексты лицензий зависимостей сборки |

`CONFIG_FILE`, `ENV_FILE` и `STT_LANGUAGE` можно передать Make явно.
CLI доступен через `cargo run --locked -- ...` или собранный бинарник:

```bash
cargo run --locked -- --help
cargo run --locked -- config-check --config infra/env/config.yaml
cargo run --locked -- env --config infra/env/config.yaml --output .env
cargo run --locked -- serve --env-file .env
```

`--config` и `--env-file` взаимоисключающие. Относительные пути CLI отсчитываются от
текущего рабочего каталога. При запуске вне checkout передавайте вычисленные
пути к подготовленным файлам. Формат настроек и протокол API имеют версию 1.

## Устройство

`src/` содержит `runtime`, `agents`, `models`, `speech`, `bootstrap`, `core`, `api`
и `cli`; `tests/` — поведенческие и интеграционные проверки. `infra/env/` хранит
пример конфигурации; `packaging/` и `scripts/` — ресурсы и инструменты сборки.
Временные планы, сравнения и сборки размещаются в игнорируемой `tmp/`, зависимости
компилятора — в `target/`. Стабильная документация — в `docs/`.

- [Архитектура](docs/architecture.md) и [подключение модулей](docs/extending-core.md).
- [Конфигурация](docs/configuration.md), [API](docs/api.md), [STT](docs/stt.md).
- [Сборка и Desktop](docs/packaging.md), [Docker на Linux через SSH](docs/docker.md).
- [Правила разработки](docs/development-rules.md).

Проверки запускаются локально; GitHub Actions в монорепозитории не настроены.
Готовый helper собирается для macOS arm64. Подготовка нативного runtime для разработки
описана в [упаковке](docs/packaging.md); stdin PCM использует POSIX-механизмы.

Лицензия — [Apache License 2.0](LICENSE).
