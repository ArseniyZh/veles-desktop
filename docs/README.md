# Документация для разработчиков

Начало работы, требования и общие команды — в [корневом README](../README.md).
Примеры команд выполняются из каталога, указанного в конкретной инструкции;
пути к исходникам отсчитываются от корня соответствующего компонента.

| Задача | Документ |
| --- | --- |
| Собрать приложение, проверить подпись и DMG | [Единая сборка](release.md) |
| Разобраться в Core и границах модулей | [Архитектура Core](../core/docs/architecture.md) |
| Добавить агента или провайдер | [Расширение Core](../core/docs/extending-core.md) |
| Настроить и запустить API | [Запуск Core](../core/README.md), [настройки](../core/docs/configuration.md), [API](../core/docs/api.md) |
| Настроить STT и внешние модели | [Распознавание речи](../core/docs/stt.md) |
| Собрать отдельный Core helper | [Упаковка Core](../core/docs/packaging.md) |
| Работать с серверным Docker-окружением | [Docker на homeserver](../core/docs/docker.md) |
| Изменять Rust-код | [Правила Core](../core/docs/development-rules.md) |
| Разобраться в Desktop | [Запуск Desktop](../desktop/README.md), [архитектура](../desktop/docs/architecture.md) |
| Добавить UI-компонент | [Тема и UI](../desktop/docs/ui-foundation.md), [ресурсы](../desktop/assets/README.md) |
| Изменить запись или воспроизведение | [Захват аудио](../desktop/docs/audio-recording.md), [плеер](../desktop/docs/recording-player.md) |
| Изменить меню строки состояния и его иконки | [Меню Veles](../desktop/docs/menu-bar.md) |
| Изменить хранение, схему SQLite или резервные копии | [Локальные данные](../desktop/docs/local-data.md) |
| Настроить локальную подпись и диагностировать TCC | [Подпись Desktop](../desktop/docs/local-signing.md) |

В `docs/` хранятся действующие контракты, инструкции и архитектурные ограничения.
Планы, результаты разовых проверок и история промежуточных этапов относятся к
игнорируемому `tmp/`; постоянные инструкции на них не ссылаются.
