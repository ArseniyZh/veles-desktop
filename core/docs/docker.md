# Необязательное Docker-окружение Core

Docker используется для серверного API и проверок Rust на Linux. Он не требуется
для установленного Veles или разработки macOS-приложения. Команды этого документа
выполняются из `core/` в checkout на выбранном Linux-сервере.

## Требования

Нужны Linux, Docker с Compose и SSH-доступ к собственному окружению.
Wrapper `infra/docker/compose.sh` проверяет Linux и наличие `SSH_CONNECTION`:
локальный запуск на Mac и запуск вне SSH-сессии отклоняются. Конкретный адрес
или SSH-псевдоним серверу не назначен. Подключитесь своим обычным способом,
разместите checkout в выбранном каталоге и перейдите в его `core/`.
Wrapper проверяет платформу и тип сеанса, но не имя хоста.

## Подготовка и запуск

Соберите образы:

```bash
make docker-build
```

Создайте рабочий конфиг из шаблона, установив собственный случайный токен:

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
запущенного API; `docker-up` использует собранный образ и ожидает healthcheck.
Конфигурация и доступ к сети описаны в [настройках Core](configuration.md).

## Обновление и диагностика

| Задача | Команда |
| --- | --- |
| Проверить исходники и тесты | `make docker-test` или `make docker-check` |
| Обновить runtime или зависимости | `make docker-build`, затем `make docker-up` |
| Применить новый рабочий YAML | `make docker-config-check`, затем `make docker-restart` |
| Посмотреть состояние и логи | `make docker-ps`, `make docker-logs` |
| Остановить сервис | `make docker-down` |
| Запустить отдельный набор тестов | `make docker-test TEST_ARGS='--test configuration'` |

Автоматического reload нет. Тесты читают текущие Rust-исходники через bind mount;
изменение runtime требует пересборки. `docker-down` не удаляет volume Cargo.
Проверки выполняйте последовательно: имя контейнера инструментов фиксировано.

Не переносите рабочие YAML/ENV, секреты и модели вместе с исходниками.
Инструмент доставки checkout выбирается отдельно и не является зависимостью проекта.

## Контейнеры и ресурсы

`compose.yaml` и `infra/docker/Dockerfile` используют контекст `core/`.
Compose-проект — `veles-core`, контейнер API — `veles_core_api`,
контейнер тестов — `veles_core_tools`. Образы — `veles-core:local`
и `veles-core:tools`.

Runtime содержит release-бинарник и ONNX Runtime. Tools содержит Cargo
и инструменты проверки. Исходники монтируются только для чтения; процессы
используют UID/GID пользователя SSH-сессии. Временный каталог контейнера
допускает исполнение build scripts и очищается после завершения.
Артефакты Cargo сохраняются в volume `veles_core_cargo_target`.

Контекст сборки исключает рабочие настройки, ключи, модели и локальные кеши.
Wrapper не читает `.env` для подстановок Compose. При запуске Core создаёт
приватный ENV-снимок в контейнерном временном каталоге.

## Сеть и границы

API использует Linux `network_mode: host` и слушает loopback сервера;
порт задаётся в рабочем YAML. Для доступа с другой машины используйте SSH-туннель
к loopback-порту через собственное SSH-подключение. Bearer-токен обязателен
и при работе через туннель. Не публикуйте API напрямую в интернет.

Это окружение проверяет Linux Core. Оно не проверяет захват macOS, системный
ввод, разрешения или установку Desktop; для них нужна подписанная macOS-сборка.
