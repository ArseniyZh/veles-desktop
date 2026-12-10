FROM rust:1.100.1-bookworm AS development
RUN apt-get update && apt-get install -y --no-install-recommends curl unzip ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /workspace
COPY Cargo.toml Cargo.lock rust-toolchain.toml Makefile ./
COPY src/ src/
COPY tests/ tests/
COPY scripts/ scripts/
COPY packaging/ packaging/
COPY README.md LICENSE ./
RUN cargo build --release --locked && bash scripts/native-runtime.sh && chmod -R a+rwX /usr/local/cargo /workspace/target
ENV CARGO_TARGET_DIR=/tmp/veles-target

FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libgomp1 libstdc++6 && rm -rf /var/lib/apt/lists/* && useradd --create-home --uid 1000 app
COPY --from=development /workspace/target/release/veles-core /usr/local/bin/veles-core
COPY --from=development /workspace/runtime/native/libonnxruntime.so /usr/local/bin/libonnxruntime.so
COPY --from=development /workspace/runtime/native/ONNXRuntime-LICENSE.txt /usr/share/doc/veles-core/ONNXRuntime-LICENSE.txt
COPY --from=development /workspace/runtime/native/ONNXRuntime-ThirdPartyNotices.txt /usr/share/doc/veles-core/ONNXRuntime-ThirdPartyNotices.txt
USER app
WORKDIR /workspace
CMD ["veles-core", "--help"]
