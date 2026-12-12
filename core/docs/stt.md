# Распознавание речи в Core

Команды и пути к исходникам ниже отсчитываются от `core/`. Стандартные веса
GigaAM находятся в пользовательском кеше вне репозитория и установщика.
Путь к ним Core определяет автоматически; в конфигурации достаточно `provider: gigaam`.
Локальные `models/` нужны только при самостоятельной подготовке другого движка.

Core поддерживает два независимых режима: обработку готовой записи и потоковую
диктовку. Основная модель — GigaAM-v3 E2E RNN-T, русский язык. Значение `auto`
для неё также означает русский; английский поддерживает адаптер Whisper.
Desktop, микрофон, запись звонков и установщик находятся
за пределами этих модулей. STT не выполняет распознанные команды.

## Форматы и контракты

Записи принимаются как WAV PCM: mono, 16 бит, 16000 Гц. Поток принимает `pcm_s16le`:
те же параметры, little-endian, без WAV-заголовка. Конвертация не выполняется.
Один сэмпл занимает два байта; каждый PCM-чанк должен содержать целое число сэмплов.
Это внутренний протокол, не RTP и не MIME `audio/L16`.

| Режим | Порт | Вход | Выход |
| --- | --- | --- | --- |
| Запись | `RecordingTranscriber.transcribe_recording` | `RecordingRequest`: путь и язык | `DiarizedTranscript`: текст и сегменты со спикерами |
| Поток | `StreamingRecognizer.recognize_stream` | Ограниченный mpsc-канал PCM, язык и context | События через `StreamEventSink` |

Порты находятся в `src/speech/contracts.rs`. Нет общего метода с флагом режима.
`SpeechServices.recordings` и `.streaming` могут присутствовать независимо.
Текущий низкоуровневый адаптер распознаёт короткие окна; он не определяет публичный
контракт потокового движка. Другая реализация может использовать нативный streaming.

## Обработка записи

По умолчанию разрешены WAV до 1 ГиБ и 2 часов. Запись обрабатывается через
[типизированный workflow](recording-workflow.md): проверка аудио, диаризация,
подготовка фрагментов и STT. Спикеры получают устойчивые в пределах записи номера.
Длинные реплики делятся примерно по 10 секунд, по возможности на паузах.
Метки остаются абсолютными, включая участки после тишины. Это границы фрагментов,
а не точное выравнивание слов. Частичные результаты не публикуются как готовая запись.

## Потоковая диктовка

Вход — `mpsc::Receiver<Result<PcmChunk>>`, где чанк содержит sequence и samples.
Последовательность начинается с нуля, пропуски и повторы отклоняются. Канал ограничен;
отправляющий владеет источником звука и соблюдает обратное давление. Core владеет
receiver и освобождает его при завершении, ошибке или отмене. Запись всего аудио
во временный файл не требуется.

`recognize_stream` подготавливает модель и публикует started после готовности.
Отправка аудио и приём событий выполняются параллельно. При остановке потребителя
нужно отменить контекст и дождаться операции; при принудительном Drop сессии
асинхронное терминальное событие не гарантируется.

События:

| Событие | Значение |
| --- | --- |
| `started` | Модель подготовлена, сессия начала обработку |
| `partial` | Новая гипотеза для текущего `utterance_id`; заменяет предыдущую ревизию |
| `final` | Подтверждённый результат фразы; больше не изменяется |
| `ended` | Обычное завершение или кооперативная отмена: `completed` / `cancelled` |
| `failed` | Ожидаемая ошибка с безопасными сведениями; затем ошибка возвращается вызывающему |

Все события содержат `session_id`. Текстовые события содержат `utterance_id`,
возрастающую `revision` и `segment`. Для ввода в стороннее приложение используйте только
`final`; `partial` предназначен для предварительного отображения и может существенно измениться.
Повторного `final` для той же фразы нет. При ошибке успешное завершение не создаётся. Отмена Tokio task отбрасывает future;
ресурсы освобождаются через владение и Drop. Если потребитель перестал принимать
события, ожидание терминального события ограничено shutdown_timeout_seconds.

Конец входного источника (EOF) подтверждает оставшуюся фразу. Кооперативная отмена
через `ExecutionContext.cancellation` останавливает ожидание аудио и инференс.
Deadline учитывается при подготовке и обработке. Каждый запуск получает свой контекст.

Текущий `WindowedStreamingRecognizer` повторно распознаёт накопленную фразу,
публикуя обновления не чаще заданного интервала. Пауза, ограничение окна или EOF
подтверждают результат. Перед началом речи сохраняется небольшой pre-roll.
Для выделения пауз применяется простая энергия сигнала, не нейросетевой VAD.
Шум, тихая речь и принудительная граница окна могут ухудшать результат.
Это оконная адаптация выбранной модели, не LocalAgreement и не нативный incremental decoder.
Задержка зависит от модели и устройства; доли секунды не гарантируются.

## Конфигурация

`stt` включает обработку записей, `stt_streaming` — диктовку. Отсутствие секции или
`null` отключает соответствующий режим. Необязательные поля получают значения
по умолчанию.
Веса не входят в Git и приложение. Пути разрешаются до проверки настроек;
поддерживается также домашний каталог пользователя.
При чтении конфигурации и запуске служебного API ничего не скачивается.
Перед первым обращением к GigaAM Core проверяет кеш и скачивает отсутствующие
или повреждённые файлы. Подготовить их заранее можно через `make prepare-models`.

Создайте пример секций STT без машинно-зависимых путей:

```bash
mkdir -p tmp
cat > tmp/stt-sections.yaml <<'YAML'
stt:
  provider: gigaam
  model_id: gigaam-v3-e2e-rnnt
  threads: 4
  startup_timeout_seconds: 60
  request_timeout_seconds: 120
  shutdown_timeout_seconds: 5
  max_audio_bytes: 4194304
  max_duration_seconds: 60
  recording:
    max_bytes: 1073741824
    max_duration_seconds: 7200
    chunk_seconds: 10
    timeout_seconds: 3600

stt_streaming:
  provider: gigaam
  model_id: gigaam-v3-e2e-rnnt
  threads: 4
  startup_timeout_seconds: 60
  request_timeout_seconds: 120
  shutdown_timeout_seconds: 5
  partial_interval_seconds: 1
  window_seconds: 15
  silence_seconds: 0.7
  silence_threshold: 0.005
  max_chunk_seconds: 0.25
  queue_capacity: 128
YAML
```

Перенесите нужные секции из `tmp/stt-sections.yaml` в рабочий
`infra/env/config.yaml`, сохранив собственные API и logging. Не добавляйте повторные
ключи. `model_path` указывать не требуется.

Необязательный `model_path` для GigaAM позволяет явно выбрать собственный каталог
ONNX-файлов; такой каталог Core не скачивает и не изменяет. Исполняемый файл движка
не требуется: Core запускает собственный Rust worker с ONNX Runtime. Вызовы сериализованы,
отмена и timeout останавливают процесс модели. Сегменты имеют точность окна
(`timing: chunk`), а не слова.

Чтобы использовать Whisper, укажите `provider: whisper.cpp`, `executable`, путь
к GGML-файлу в `model_path` и его `model_id`. Старые настройки без `provider`
сохраняют прежнее поведение Whisper. Модели двух режимов выбираются независимо.

В примере показаны значения по умолчанию для Core с явно выбранным GigaAM.
Desktop задаёт собственный профиль: окно диктовки 5 секунд и очередь 32 пакета;
его конфигурация описана в [контракте диктовки](../../desktop/docs/dictation.md).
Поля `stt.max_audio_bytes` и `max_duration_seconds` ограничивают окно одного
запроса модели. Фактическое окно не превышает ни эти лимиты, ни `recording.chunk_seconds`.
Общий лимит записи задаётся в `stt.recording`. Слишком малый лимит, в который не
помещается даже WAV с одним сэмплом, возвращает ошибку распознавания.

Режимы могут использовать разные веса и настройки. Каждый владеет отдельным
процессом, чтобы отмена диктовки не прерывала расшифровку записи. При одновременной
работе нужно учитывать память двух моделей. Одинаковые пути не дублируют веса на диске.

## CLI и Rust

```bash
cargo run --locked -- transcribe tmp/recording.wav --config infra/env/config.yaml
cargo run --locked -- transcribe tmp/recording.wav --output-format json --config infra/env/config.yaml
make transcribe AUDIO_FILE=tmp/recording.wav
```

Текстовый вывод содержит расшифровку; JSON включает сегменты и временные метки. Прогресс и
диагностика идут в stderr. Потоковая команда принимает PCM из pipe и выдаёт NDJSON:

```bash
cat tmp/audio.pcm | cargo run --locked -- stream-transcribe --config infra/env/config.yaml
cat tmp/audio.pcm | make stream-transcribe
```

Вместо `cat` можно подключить живой источник PCM. Сам Core не открывает микрофон.
CLI чтения pipe проверен на macOS и Linux; доступность pipe API на других платформах
проверяется отдельно. На уровне предметного порта источник — канал, не привязанный к stdin.

Обе команды поддерживают `--language ru|en|auto` и взаимоисключающие `--config` /
`--env-file`. Перед использованием ENV выполнить `make env`. Make поддерживает
`CONFIG_FILE` и `STT_LANGUAGE`. Коды: `0` — успех, `1` — ошибка, `2` — неверные
аргументы, `130` — отмена. Ctrl+C освобождает источник и процесс инференса.

В Rust соберите `CoreApplication::assemble(settings, modules)`, передайте
`RecordingRequest` в `core.speech.recordings` либо канал и sink в
`core.speech.streaming`. После операции, включая отказ, дождитесь `core.close()`.
Полные примеры использования портов находятся в `tests/speech.rs`, сборки —
в `tests/bootstrap.rs`.

Публичный HTTP/WS-маршрут STT отсутствует. Файловый путь CLI не является безопасным
контрактом загрузки аудио через HTTP. Переиспользование модели действует внутри одного
lifecycle `CoreApplication`; отдельные CLI-процессы не разделяют модель.

### Постоянный worker диктовки

`stream-transcribe --persistent` сохраняет модель между сессиями. После подготовки
публикует `{"kind":"ready"}`. Stdin содержит кадры с заголовком u32 big-endian:
`0xffffffff` начинает сессию, `0` завершает её, другие значения задают количество
байт PCM mono 16 кГц PCM16 little-endian. Длина чётная; длительность пакета
не превышает `stt_streaming.max_chunk_seconds`.
Каждая сессия получает новый `session_id` и обычные started/partial/final/ended.
Следующий Start отправляется после Ended. EOF между сессиями закрывает worker;
EOF внутри кадра или сессии считается ошибкой. Обычный режим raw PCM не меняется.
Микрофоном, буфером холодного старта и восстановлением аудиоустройства владеет Desktop.

## GigaAM-v3 и подготовка на Mac

Нативную ONNX-библиотеку подготовит `make native-runtime`; PyTorch, Python и
whisper-server для GigaAM не требуются. Rust использует `ort` и CPUExecutionProvider.
Подготовка сигнала и RNN-T decoder соответствуют поведению onnx-asr 0.12.0.
Это ONNX-экспорт GigaAM-v3 E2E RNN-T с пунктуацией и нормализацией текста.
Каталог файлов зафиксирован в `packaging/models/gigaam-v3-e2e-rnnt.json`:
revision, размеры и SHA-256 всех шести файлов ONNX-экспорта, включая лицензию MIT.

```bash
make prepare-models
```

На Mac кеш находится в `~/Library/Caches/Veles/models/<id>/<revision>/`.
При необходимости переменная `VELES_MODELS_DIR` меняет только корень кеша;
по умолчанию ничего задавать не требуется. Загрузка потоковая, с ограничениями
времени и размера. Проверенный временный файл заменяет назначение атомарно.
Отмена убирает неполные файлы; после аварии остатки очищаются при следующем запуске.
Межпроцессная блокировка предотвращает параллельную запись одних весов.
Готовый кеш работает без сети. При отсутствии сети и весов возвращается ошибка,
следующий запуск повторяет подготовку. Проверка SHA-256 выполняется перед запуском
нового worker; уже работающий worker переиспользуется.
`make build`, `make bundle` и общая сборка готовят кеш автоматически.
На новой машине первая STT-операция также подготовит его в пределах своего deadline.

Источники: [модель](https://huggingface.co/ai-sage/GigaAM-v3),
[ONNX-экспорт](https://huggingface.co/istupakov/gigaam-v3-onnx),
[API движка](https://istupakov.github.io/onnx-asr/usage/).

## Адаптер Whisper

Адаптер: `whisper-server` из `whisper.cpp` v1.9.6,
commit `96ec4d9823e9d0211944172da35f9f29134af990`. Проверенная многоязычная модель:
Whisper large-v3-turbo в GGML, русский выбран по умолчанию.

- Hugging Face: `ggerganov/whisper.cpp`;
- revision: `5359861c739e955e79d9a303bcbc70fb988958b1`;
- файл: `ggml-large-v3-turbo.bin`, 1624555275 байт;
- SHA-256: `1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69`.

Для разработки нужны Xcode Command Line Tools и CMake:

```bash
git clone --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp.git tmp/whisper.cpp
git -C tmp/whisper.cpp rev-parse HEAD
cmake -S tmp/whisper.cpp -B tmp/whisper.cpp/build -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF -DGGML_METAL=ON -DBUILD_SHARED_LIBS=OFF
cmake --build tmp/whisper.cpp/build --target whisper-server -j 4
```

Сверить commit с указанным выше. Бинарник — `tmp/whisper.cpp/build/bin/whisper-server`.
Веса скачать из закреплённой ревизии в отдельный каталог, например
`models/whisper.cpp/`, и проверить SHA-256:

```bash
mkdir -p models/whisper.cpp
curl --fail --location --retry 2 'https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo.bin' --output models/whisper.cpp/ggml-large-v3-turbo.bin.part
shasum -a 256 models/whisper.cpp/ggml-large-v3-turbo.bin.part
```

После совпадения суммы убрать `.part` из имени. В `executable` рабочего YAML
запишите результат `$(cd tmp/whisper.cpp/build/bin && pwd -P)/whisper-server`,
а в `model_path` — `$(cd models/whisper.cpp && pwd -P)/ggml-large-v3-turbo.bin`.
Это значения, вычисленные Bash; YAML сам эти выражения не выполняет.
Автоматической загрузки весов и упаковки whisper-server в установщик нет.
Движок и исходная модель Whisper распространяются по MIT; при распространении
бинарников включать лицензии и проверять зависимости конкретной сборки.

## Архитектура и проверки

- `src/speech/contracts.rs`: независимые порты, результаты и потоковые события.
- `src/speech/audio.rs`: проверка WAV и единый PCM-формат.
- `src/speech/recordings.rs`: ограниченное чтение записи и глобальные сегменты.
- `src/speech/streaming.rs`: сессия, ограниченная очередь, ревизии и подтверждение фраз.
- `src/speech/adapters/gigaam/`: локальный ONNX worker и IPC, подготовка GigaAM.
- `src/speech/adapters/whisper_cpp/`: процесс Whisper, HTTP и подготовка модели.
- `src/agents/transcribe.rs`: фича обработки записи через порт.
- `src/bootstrap/application.rs`: явная сборка двух режимов и lifecycle ресурсов.

Обычные тесты не требуют весов, сетевых загрузок и рабочего YAML. Они генерируют PCM
и WAV, используют тестовые порты и отдельный тестовый процесс, проверяют потоковые
события, отмену и освобождение ресурсов.
Нативные [bundle-тесты](packaging.md) проверяют автономность helper и непустую
транскрипцию с внешними весами. Такой результат не измеряет качество распознавания:
WER, временные метки на реальной речи, задержки и память оцениваются отдельно
на представительном наборе записей.

Источники: [движок](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6),
[протокол сервера](https://github.com/ggml-org/whisper.cpp/blob/v1.9.6/examples/server/README.md),
[Whisper](https://github.com/openai/whisper),
[Whisper-Streaming](https://arxiv.org/abs/2307.14743),
[SimulStreaming](https://github.com/ufal/SimulStreaming).
