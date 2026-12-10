.DEFAULT_GOAL := help

.PHONY: help install check test models build-tools-test dev local-signing local-signing-access signing-check bundle release release-check e2e release-tools-test
.PHONY: core-install core-check core-lint core-typecheck core-test core-build core-bundle core-native-runtime
.PHONY: desktop-install desktop-check desktop-analyze desktop-test desktop-native-test

help:
	@echo "make models — проверить и подготовить стандартные модели во внешнем кеше"
	@echo "make install / check / test — зависимости и проверки обоих компонентов"
	@echo "make dev — Desktop с hot reload; сначала make local-signing"
	@echo "make local-signing / local-signing-access — постоянная локальная подпись"
	@echo "make bundle — единый локальный DMG в build/distribution"
	@echo "make release — чистый checkout, Developer ID и нотарификация"
	@echo "make release-check / signing-check APP_PATH=/path/Veles.app — проверка подписи"
	@echo "make e2e DMG_PATH=/path/Veles.dmg — запуск, установка и повторный запуск"
	@echo "make release-tools-test APP_PATH=/path/Veles.app — проверки отказов E2E"
	@echo "make core-install — получить зависимости Core из Cargo.lock"
	@echo "make core-check — форматирование, Clippy, cargo check и тесты Core"
	@echo "make core-lint / core-typecheck / core-test — отдельные проверки Core"
	@echo "make core-build — release-бинарник core/target/release/veles-core"
	@echo "make core-bundle — core/tmp/bundle/VelesCore.app для macOS arm64"
	@echo "make core-native-runtime — подготовить ONNX Runtime без весов моделей"
	@echo "make desktop-check / desktop-test / desktop-native-test — проверки Desktop"
	@echo "make build-tools-test — проверки состояния исходников для сборки"

install: core-install desktop-install
check: core-check desktop-check build-tools-test
test: core-test desktop-test build-tools-test
models:
	$(MAKE) -C core prepare-models

build-tools-test:
	bash scripts/test-source-state.sh
	bash scripts/test-core-bundle-flags.sh
	bash desktop/scripts/test-dev.sh

dev local-signing local-signing-access:
	$(MAKE) -C desktop $@

bundle release:
	bash scripts/release.sh $@

release-check:
	bash desktop/scripts/verify-release.sh "$(APP_PATH)"

signing-check:
	bash desktop/scripts/check-local-signing.sh "$(APP_PATH)"

e2e:
	bash desktop/scripts/e2e-bundle.sh "$(DMG_PATH)" build/e2e

release-tools-test:
	bash desktop/scripts/test-release-tools.sh "$(APP_PATH)"

core-install core-check core-lint core-typecheck core-test core-build core-bundle core-native-runtime:
	$(MAKE) -C core $(patsubst core-%,%,$@)

desktop-install desktop-check desktop-analyze desktop-test desktop-native-test:
	$(MAKE) -C desktop $(patsubst desktop-%,%,$@)
