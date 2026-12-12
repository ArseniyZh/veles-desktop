.DEFAULT_GOAL := help

.PHONY: help install check format-check analyze test native-test dev local-signing local-signing-access signing-check bundle release release-check e2e release-tools-test
help:
	@echo "make install / check — зависимости и проверки Desktop"
	@echo "make dev — debug-сборка, штатный запуск Veles и подключение Flutter"
	@echo "make local-signing — постоянная бесплатная подпись для локальной разработки"
	@echo "make local-signing-access — однократное разрешение codesign на ключ Veles"
	@echo "make signing-check APP_PATH=/path/to/Veles.app — проверка устойчивой подписи"
	@echo "make bundle — локальный DMG; использует локальную подпись после local-signing"
	@echo "make release — чистые закреплённые исходники, Developer ID и нотарификация"
	@echo "make release-check — проверка установленного приложения без загрузки моделей"
	@echo "make e2e DMG_PATH=/path/to/Veles.dmg — запуск из DMG, копирование и повторный запуск"
	@echo "make release-tools-test APP_PATH=/path/to/Veles.app — проверки отказов E2E-инструментов"

install:
	flutter pub get --enforce-lockfile

check: install format-check analyze test native-test

format-check:
	dart format --output=none --set-exit-if-changed lib test

analyze:
	flutter analyze --fatal-infos

test:
	flutter test

native-test:
	bash scripts/test-native-dictation.sh
	bash scripts/test-native-dictation-panel.sh
	bash scripts/test-native-import.sh
	bash scripts/test-native-models.sh
	bash scripts/test-native-transcription.sh
	bash scripts/test-native-audio.sh
	bash scripts/test-native-player.sh
	bash scripts/test-native-menu.sh

dev:
	bash scripts/dev.sh

local-signing:
	bash scripts/setup-local-signing.sh

local-signing-access:
	bash scripts/authorize-local-signing.sh

signing-check:
	bash scripts/check-local-signing.sh "$(APP_PATH)"

bundle release:
	$(MAKE) -C .. $@

release-check:
	bash scripts/verify-release.sh "$(APP_PATH)"

e2e:
	bash scripts/e2e-bundle.sh "$(DMG_PATH)" build/e2e

release-tools-test:
	bash scripts/test-release-tools.sh "$(APP_PATH)"
