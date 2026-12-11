.DEFAULT_GOAL := help
export PATH := $(HOME)/.cargo/bin:$(PATH)
CARGO ?= $(if $(wildcard $(HOME)/.cargo/bin/cargo),$(HOME)/.cargo/bin/cargo,cargo)
RUSTFMT ?= $(if $(wildcard $(HOME)/.cargo/bin/rustfmt),$(HOME)/.cargo/bin/rustfmt,rustfmt)
CONFIG_FILE ?= infra/env/config.yaml
ENV_FILE ?= .env
RUN := $(CARGO) run --locked --
COMPOSE := bash infra/docker/compose.sh
TOOLS := $(COMPOSE) run --rm --no-deps --pull never --name veles_core_tools tools
TEST_ARGS ?=
AUDIO_FILE ?=
STT_LANGUAGE ?= ru

.PHONY: help install config-check env run transcribe stream-transcribe lint format typecheck test check build bundle native-runtime licenses prepare-models
.PHONY: docker-build docker-up docker-down docker-restart docker-logs docker-ps docker-test docker-check docker-config-check
help:
	@echo "make install — получить зависимости Cargo.lock"
	@echo "make native-runtime — подготовить ONNX Runtime без установки Python"
	@echo "make config-check / env / run — проверить настройки, создать ENV, запустить Core"
	@echo "make transcribe AUDIO_FILE=/path/audio.wav STT_LANGUAGE=ru — распознать WAV"
	@echo "make stream-transcribe — PCM из stdin, события NDJSON в stdout"
	@echo "make format / lint / typecheck / test / check — проверки Rust"
	@echo "make build / bundle — release-бинарник / macOS arm64 helper"
	@echo "make licenses — лицензии зависимостей Cargo"
	@echo "make docker-build / docker-up / docker-down / docker-check — только на homeserver"
install:
	$(CARGO) fetch --locked
	@mkdir -p tmp
native-runtime:
	bash scripts/native-runtime.sh
	bash scripts/diarization-runtime.sh
prepare-models:
	$(RUN) prepare-models
config-check:
	$(RUN) config-check --config "$(CONFIG_FILE)"
env:
	$(RUN) env --config "$(CONFIG_FILE)" --output "$(ENV_FILE)"
run: env
	$(RUN) serve --env-file "$(ENV_FILE)"
transcribe:
	@test -n "$(AUDIO_FILE)" || { echo "Укажите AUDIO_FILE=/path/audio.wav" >&2; exit 2; }
	@$(RUN) transcribe "$(AUDIO_FILE)" --language "$(STT_LANGUAGE)" --config "$(CONFIG_FILE)"
stream-transcribe:
	@$(RUN) stream-transcribe --language "$(STT_LANGUAGE)" --config "$(CONFIG_FILE)"
lint:
	$(CARGO) fmt --all -- --check
	$(RUSTFMT) --edition 2024 --check tests/fixtures/*.rs
	$(CARGO) clippy --locked --all-targets -- -D warnings
format:
	$(CARGO) fmt --all
	$(RUSTFMT) --edition 2024 tests/fixtures/*.rs
typecheck:
	$(CARGO) check --locked --all-targets
test:
	$(CARGO) test --locked $(TEST_ARGS)
check: lint typecheck test
build:
	$(CARGO) build --locked --release
	target/release/veles-core prepare-models
bundle:
	CARGO="$(CARGO)" bash scripts/bundle.sh
licenses:
	@$(CARGO) build --locked --release >&2
	@$(CARGO) metadata --locked --format-version 1 --filter-platform "$$(rustc -vV | sed -n 's/^host: //p')" | target/release/veles-core license-report

docker-build:
	$(COMPOSE) --profile tools build core tools
docker-up:
	$(COMPOSE) up -d --no-build --wait --wait-timeout 30 core
docker-down:
	$(COMPOSE) down
docker-restart:
	$(COMPOSE) restart core
docker-logs:
	$(COMPOSE) logs -f core
docker-ps:
	$(COMPOSE) ps
docker-test:
	$(TOOLS) cargo test --locked $(TEST_ARGS)
docker-check:
	$(TOOLS) make check
docker-config-check:
	$(COMPOSE) run --rm --no-deps --pull never --name veles_core_tools core veles-core config-check --config /workspace/infra/env/config.yaml
