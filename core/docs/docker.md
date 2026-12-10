# Docker-окружение Core на homeserver

Docker-команды выполняются только через `ssh homeserver`. Wrapper
`infra/docker/compose.sh` требует Linux и SSH-сессию. На Mac используйте Cargo
и Make без Docker. Все команды Core выполняются из его каталога `core/`.
SSH-псевдоним `homeserver` настраивается на машине разработчика; параметры
подключения не входят в репозиторий.

## Подготовка checkout

Доставьте монорепозиторий на homeserver. Пример использует относительный каталог
`projects/veles-desktop` от домашнего каталога SSH-пользователя; замените его
на выбранное расположение своего checkout:

```bash
ssh homeserver
cd projects/veles-desktop/core
make docker-build
```

Рабочий конфиг на сервере создаётся отдельно из `infra/env/config.yaml.example`:

```bash
(
  umask 077
  set -o noclobber
  token="$(openssl rand -hex 32)" || exit 1
  sed "s/auth_token: null/auth_token: $token/" infra/env/config.yaml.example > infra/env/config.yaml
)
make docker-config-check
make docker-test
make docker-up
make docker-ps
```

Команда не выводит токен и не заменяет существующий конфиг. Проверки не требуют
запуска API; `docker-up` использует готовый образ и ожидает healthcheck.
Для одной команды с Mac:

```bash
ssh homeserver 'cd projects/veles-desktop/core && make docker-test'
```

## Обновление и диагностика

| Изменение или задача | Команда на сервере |
| --- | --- |
| Проверить исходники и тесты | `make docker-test` или `make docker-check` |
| Обновить работающий Core или зависимости | `make docker-build`, затем `make docker-up` |
| Изменить рабочий YAML | `make docker-config-check`, затем `make docker-restart` |
| Посмотреть состояние и логи | `make docker-ps`, `make docker-logs` |
| Остановить проект | `make docker-down` |
| Запустить отдельный набор тестов | `make docker-test TEST_ARGS='--test configuration'` |

Автоматического reload нет. Тесты используют текущие Rust-исходники через bind mount;
обновление runtime-бинарника требует явной пересборки. `docker-down` не удаляет
volume с артефактами Cargo. Проверки выполняются последовательно: имя одноразового
контейнера инструментов фиксировано.

## Синхронизация исходников

Можно использовать локальный Mutagen с направлением `one-way-safe` от Mac
к homeserver. `mutagen.yml` и его lock-файл исключены из Git; они не являются
обязательной частью checkout и настраиваются отдельно на рабочем компьютере.
Из каталога с этой локальной конфигурацией:

```bash
mutagen project list
mutagen project flush
```

Не синхронизируйте рабочие YAML/ENV, Git, модели, зависимости, кеши и `tmp/`.
Изменение настроек на Mac не должно заменять серверный конфиг.

## Контейнеры и ресурсы

`compose.yaml` и `infra/docker/Dockerfile` используют контекст `core/`, а не весь
монорепозиторий. Compose-проект называется `veles-core`, контейнер API —
`veles_core_api`, одноразовый контейнер тестов — `veles_core_tools`.
Образы: `veles-core:local` и `veles-core:tools`.

Runtime содержит release-бинарник и ONNX Runtime. Tools содержит Cargo и инструменты
проверки. Исходники монтируются только для чтения в рабочий каталог контейнера;
процессы работают с UID/GID SSH-пользователя. Временный каталог контейнера допускает
исполнение build scripts и очищается после завершения. Сборки Cargo сохраняются
в volume `veles_core_cargo_target`, доступном как `target/` рабочего каталога.

Контекст сборки разрешает только Cargo-метаданные, исходники, тесты, scripts,
packaging-ресурсы, README и лицензии. Рабочие настройки, ключи, Mutagen и модели
в образ не попадают. Wrapper не читает `.env` для подстановок Compose.
При старте Core создаёт приватный ENV-снимок в контейнерном временном каталоге.

## Сеть

API использует Linux `network_mode: host` и слушает loopback homeserver;
порт задаётся в рабочем YAML. Для доступа с Mac нужен SSH-туннель, например:

```bash
ssh -N -L 8765:127.0.0.1:8765 homeserver
```

Bearer-токен остаётся обязательным. Это окружение проверяет Linux Core;
проверки Desktop и macOS-установщика выполняются отдельно.
