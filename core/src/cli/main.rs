use crate::{
    agents::transcribe::{TRANSCRIBE_AGENT_ID, TranscribeInput},
    api::application::create_app,
    bootstrap::application::CoreApplication,
    cli::io::{Input, Output},
    core::configuration::{self, LogLevel, Settings},
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::{AgentInvocation, ExecutionContext, RunResult},
    speech::contracts::{
        PCM_BYTES_PER_SECOND, PcmChunk, SAMPLE_WIDTH, SpeechLanguage, SpeechStreamEvent,
        StreamEventSink,
    },
};
use async_trait::async_trait;
use clap::{Args, Parser, Subcommand, ValueEnum};
use std::{future::IntoFuture, path::PathBuf, sync::Arc, time::Duration};
use tokio::{
    sync::{Mutex, mpsc},
    time::Instant,
};
#[derive(Parser)]
#[command(name = "veles-core", version, about = "Локальный движок Veles")]
pub struct Cli {
    #[command(subcommand)]
    pub command: Command,
}
#[derive(Args)]
pub struct ConfigSource {
    #[arg(long,default_value=configuration::DEFAULT_CONFIG,conflicts_with="env_file")]
    pub config: PathBuf,
    #[arg(long)]
    pub env_file: Option<PathBuf>,
}
#[derive(Clone, Copy, ValueEnum)]
pub enum Language {
    Ru,
    En,
    Auto,
}
impl Language {
    pub fn speech(self) -> Option<SpeechLanguage> {
        match self {
            Self::Ru => Some(SpeechLanguage::Ru),
            Self::En => Some(SpeechLanguage::En),
            Self::Auto => None,
        }
    }
}
#[derive(Clone, Copy, ValueEnum)]
pub enum OutputFormat {
    Text,
    Json,
}
#[derive(Subcommand)]
pub enum Command {
    ConfigCheck {
        #[arg(long,default_value=configuration::DEFAULT_CONFIG)]
        config: PathBuf,
    },
    Env {
        #[arg(long,default_value=configuration::DEFAULT_CONFIG)]
        config: PathBuf,
        #[arg(long,default_value=configuration::DEFAULT_ENV)]
        output: PathBuf,
    },
    Serve {
        #[command(flatten)]
        source: ConfigSource,
    },
    Transcribe {
        audio_path: PathBuf,
        #[arg(long, value_enum, default_value = "ru")]
        language: Language,
        #[arg(long, value_enum, default_value = "text")]
        output_format: OutputFormat,
        #[arg(long)]
        progress_path: Option<PathBuf>,
        #[command(flatten)]
        source: ConfigSource,
    },
    StreamTranscribe {
        #[arg(long, value_enum, default_value = "ru")]
        language: Language,
        #[arg(long)]
        persistent: bool,
        #[command(flatten)]
        source: ConfigSource,
    },
    #[command(hide = true)]
    HealthCheck {
        #[command(flatten)]
        source: ConfigSource,
    },
    #[command(hide = true)]
    LicenseReport,
    PrepareModels {
        #[arg(long, value_enum, default_value = "text")]
        output_format: OutputFormat,
        #[arg(long)]
        progress_path: Option<PathBuf>,
    },
    CheckModels {
        #[arg(long)]
        progress_path: Option<PathBuf>,
    },
    #[command(hide = true)]
    GigaamWorker {
        #[arg(long)]
        model_path: PathBuf,
        #[arg(long)]
        threads: usize,
    },
    #[command(hide = true)]
    DiarizationWorker {
        #[arg(long)]
        audio_path: PathBuf,
        #[arg(long)]
        segmentation: PathBuf,
        #[arg(long)]
        embedding: PathBuf,
        #[arg(long)]
        threads: usize,
        #[arg(long)]
        parent_pid: Option<u32>,
    },
}
impl ConfigSource {
    async fn load(self) -> Result<Settings> {
        tokio::task::spawn_blocking(move || match self.env_file {
            Some(path) => configuration::load_environment(&path),
            None => configuration::load_configuration(&self.config),
        })
        .await
        .map_err(|error| {
            CoreError::caused_by(ErrorCode::Configuration, "Ошибка чтения настроек", error)
        })?
    }
}

pub fn configure_logging(level: LogLevel) {
    let level = match level {
        LogLevel::DEBUG => "debug",
        LogLevel::INFO => "info",
        LogLevel::WARNING => "warn",
        LogLevel::ERROR | LogLevel::CRITICAL => "error",
    };
    let _already_configured = tracing_subscriber::fmt()
        .with_env_filter(level)
        .with_writer(std::io::stderr)
        .with_ansi(false)
        .try_init();
}
pub(super) async fn interrupted() -> Result<()> {
    #[cfg(unix)]
    {
        let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
            .map_err(signal_error)?;
        tokio::select! {
            result = tokio::signal::ctrl_c() => result.map_err(signal_error),
            _ = term.recv() => Ok(()),
        }
    }
    #[cfg(not(unix))]
    {
        tokio::signal::ctrl_c().await.map_err(signal_error)
    }
}

fn signal_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Ошибка обработчика завершения",
        error,
    )
}

pub(super) struct ConsoleEvents(pub(super) Mutex<Output>);
#[async_trait]
impl StreamEventSink for ConsoleEvents {
    async fn publish(&self, event: SpeechStreamEvent) -> Result<()> {
        let line = serde_json::to_string(&event).map_err(|e| {
            CoreError::caused_by(
                ErrorCode::EngineFailed,
                "Не удалось сериализовать событие",
                e,
            )
        })?;
        self.0.lock().await.write(&(line + "\n")).await
    }
}
async fn pcm_producer(
    mut input: Input,
    sender: mpsc::Sender<Result<PcmChunk>>,
    chunk_bytes: usize,
) -> Result<()> {
    let mut sequence = 0;
    loop {
        let mut bytes = vec![0; chunk_bytes];
        let mut filled = 0;
        let mut eof = false;
        while filled < chunk_bytes {
            let count = input.read(&mut bytes[filled..]).await?;
            if count == 0 {
                eof = true;
                break;
            }
            filled += count;
        }
        bytes.truncate(filled);
        if !bytes.is_empty() {
            if sender
                .send(Ok(PcmChunk {
                    sequence,
                    samples: bytes,
                }))
                .await
                .is_err()
            {
                return Ok(());
            }
            sequence += 1;
        }
        if eof {
            return Ok(());
        }
    }
}
async fn stream(
    core: &CoreApplication,
    language: Language,
    context: &ExecutionContext,
) -> Result<i32> {
    let settings = core.settings.stt_streaming.as_ref().ok_or_else(|| {
        CoreError::new(
            ErrorCode::Configuration,
            "Для диктовки задайте секцию stt_streaming в конфигурации",
        )
    })?;
    let recognizer =
        core.speech.streaming.as_ref().ok_or_else(|| {
            CoreError::new(ErrorCode::Configuration, "Потоковый STT не подключён")
        })?;
    let input = Input::new()?;
    let events = Arc::new(ConsoleEvents(Mutex::new(Output::new()?)));
    let (sender, receiver) = mpsc::channel(settings.queue_capacity);
    let error_sender = sender.clone();
    let chunk_bytes = ((settings.max_chunk_seconds * PCM_BYTES_PER_SECOND as f64) as usize)
        / SAMPLE_WIDTH
        * SAMPLE_WIDTH;
    let mut producer = tokio::spawn(async move {
        if let Err(error) = pcm_producer(input, sender, chunk_bytes).await {
            let _closed = error_sender.send(Err(error)).await;
        }
    });
    let operation = recognizer.recognize_stream(receiver, language.speech(), events, context);
    tokio::pin!(operation);
    let result = tokio::select! {
        result = &mut operation => result,
        signal = interrupted() => {
            context.cancellation.cancel();
            signal.and(operation.await)
        }
    };
    producer.abort();
    match (&mut producer).await {
        Ok(()) => {}
        Err(e) if e.is_cancelled() => {}
        Err(e) => {
            return Err(CoreError::caused_by(
                ErrorCode::EngineFailed,
                "Ошибка чтения stdin",
                e,
            ));
        }
    };
    result?;
    Ok(if context.cancellation.is_cancelled() {
        130
    } else {
        0
    })
}
fn complete_application<T>(operation: Result<T>, shutdown: Result<()>) -> Result<T> {
    match operation {
        Ok(value) => shutdown.map(|()| value),
        Err(error) => {
            if let Err(cleanup) = shutdown {
                tracing::error!(error=?cleanup,"Ошибка завершения Core после отказа операции");
            }
            Err(error)
        }
    }
}

pub async fn run(command: Command) -> Result<i32> {
    match command {
        Command::ConfigCheck { config } => {
            ConfigSource {
                config,
                env_file: None,
            }
            .load()
            .await?;
            Output::new()?.write("Конфигурация корректна\n").await?;
            Ok(0)
        }
        Command::Env { config, output } => {
            tokio::task::spawn_blocking(move || {
                configuration::export_environment(&config, &output)
            })
            .await
            .map_err(|error| {
                CoreError::caused_by(ErrorCode::Configuration, "Ошибка генерации настроек", error)
            })??;
            Output::new()?.write("Runtime-файл создан\n").await?;
            Ok(0)
        }
        Command::HealthCheck { source } => health_check(source).await,
        Command::PrepareModels {
            output_format,
            progress_path,
        } => super::models::run(super::models::Action::Prepare, output_format, progress_path).await,
        Command::CheckModels { progress_path } => {
            super::models::run(
                super::models::Action::Check,
                OutputFormat::Json,
                progress_path,
            )
            .await
        }
        Command::LicenseReport => {
            let text = tokio::task::spawn_blocking(crate::cli::licenses::collect)
                .await
                .map_err(|e| {
                    CoreError::caused_by(ErrorCode::Configuration, "Ошибка сбора лицензий", e)
                })??;
            Output::new()?.write(&text).await?;
            Ok(0)
        }
        Command::GigaamWorker { .. } | Command::DiarizationWorker { .. } => Err(CoreError::new(
            ErrorCode::Configuration,
            "Worker запускается синхронно",
        )),
        Command::Serve { source } => serve(source).await,
        Command::Transcribe {
            audio_path,
            language,
            output_format,
            progress_path,
            source,
        } => transcribe(audio_path, language, output_format, progress_path, source).await,
        Command::StreamTranscribe {
            language,
            persistent,
            source,
        } => {
            let settings = source.load().await?;
            configure_logging(settings.logging.level);
            let core = CoreApplication::assemble(settings, vec![]).await?;
            let context = ExecutionContext::default();
            let result = if persistent {
                super::streaming_worker::run(&core, language.speech(), &context).await
            } else {
                stream(&core, language, &context).await
            };
            let closed = core.close().await;
            complete_application(result, closed)
        }
    }
}

async fn serve(source: ConfigSource) -> Result<i32> {
    let settings = source.load().await?;
    configure_logging(settings.logging.level);
    let address = settings.api.socket_addr()?;
    let core = CoreApplication::assemble(settings, vec![]).await?;
    let result = async {
        let listener = tokio::net::TcpListener::bind(address).await.map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось запустить API", e)
        })?;
        let shutdown = tokio_util::sync::CancellationToken::new();
        let server = axum::serve(listener, create_app(&core.settings))
            .with_graceful_shutdown(shutdown.clone().cancelled_owned())
            .into_future();
        tokio::pin!(server);
        let result = tokio::select! {
            result = &mut server => result,
            signal = interrupted() => {
                shutdown.cancel();
                let result = match tokio::time::timeout(Duration::from_secs(core.settings.api.shutdown_timeout_seconds), &mut server).await {
                    Ok(result) => result,
                    Err(_) => {
                        tracing::warn!("Истекло время штатного завершения API");
                        Ok(())
                    }
                };
                signal?;
                result
            }
        };
        result.map_err(|e| CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка API", e))
    }
    .await;
    let closed = core.close().await;
    complete_application(result, closed)?;
    Ok(0)
}

async fn transcribe(
    audio_path: PathBuf,
    language: Language,
    output_format: OutputFormat,
    progress_path: Option<PathBuf>,
    source: ConfigSource,
) -> Result<i32> {
    let settings = source.load().await?;
    configure_logging(settings.logging.level);
    let options = settings.stt.as_ref().ok_or_else(|| {
        CoreError::new(
            ErrorCode::Configuration,
            "Для транскрибации задайте секцию stt в конфигурации",
        )
    })?;
    let mut context = ExecutionContext {
        deadline: Some(
            Instant::now()
                + Duration::from_secs_f64(
                    options.engine.startup_timeout_seconds + options.recording.timeout_seconds,
                ),
        ),
        ..Default::default()
    };
    if let Some(path) = progress_path {
        context.events = std::sync::Arc::new(super::progress::ProgressFile { path });
    }
    let input = TranscribeInput {
        audio_path: audio_path.into_os_string().into_string().map_err(|_| {
            CoreError::new(
                ErrorCode::InvalidInput,
                "Путь аудио должен быть корректным UTF-8",
            )
        })?,
        language: language.speech(),
    };
    let invocation = AgentInvocation {
        agent_id: TRANSCRIBE_AGENT_ID.into(),
        payload: serde_json::to_value(input).map_err(|error| {
            CoreError::caused_by(
                ErrorCode::InvalidInput,
                "Некорректный запрос транскрибации",
                error,
            )
        })?,
    };
    let core = CoreApplication::assemble(settings, vec![]).await?;
    let operation = core.runtime.execute(invocation, context.clone());
    tokio::pin!(operation);
    let result = tokio::select! {
        result = &mut operation => result,
        signal = interrupted() => {
            context.cancellation.cancel();
            signal.and(operation.await)
        }
    };
    let closed = core.close().await;
    let result = complete_application(result, closed)?;
    match result {
        RunResult::Completed { output, .. } => {
            let transcript: crate::speech::recording_workflow::contracts::DiarizedTranscript =
                serde_json::from_value(output).map_err(|error| {
                    CoreError::caused_by(
                        ErrorCode::EngineFailed,
                        "Некорректный контракт транскрибации",
                        error,
                    )
                })?;
            let text = match output_format {
                OutputFormat::Json => serde_json::to_string(&transcript).map_err(|error| {
                    CoreError::caused_by(ErrorCode::EngineFailed, "Некорректный результат", error)
                })?,
                OutputFormat::Text => transcript.text,
            };
            Output::new()?.write(&(text + "\n")).await?;
            Ok(0)
        }
        RunResult::Cancelled { .. } => Ok(130),
        RunResult::Failed { error, .. } => {
            tracing::error!(code=?error.code,"{}",error.message);
            Ok(1)
        }
    }
}

async fn health_check(source: ConfigSource) -> Result<i32> {
    let settings = source.load().await?;
    let url = format!("http://{}/api/v1/health", settings.api.socket_addr()?);
    let response = reqwest::Client::builder()
        .no_proxy()
        .timeout(Duration::from_secs(2))
        .build()
        .map_err(|e| CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось проверить API", e))?
        .get(url)
        .bearer_auth(settings.api.auth_token.expose())
        .send()
        .await
        .map_err(|e| CoreError::caused_by(ErrorCode::EngineFailed, "API недоступен", e))?;
    if response.status().as_u16() != 200 {
        return Err(CoreError::new(ErrorCode::EngineFailed, "API не готов"));
    }
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::complete_application;
    use crate::error::{CoreError, ErrorCode};

    #[test]
    fn shutdown_preserves_the_operation_result_and_observes_close_failures() {
        let operation_error = || CoreError::new(ErrorCode::InvalidAudio, "Исходный отказ");
        let close_error = || CoreError::new(ErrorCode::EngineFailed, "Ошибка завершения");
        for (operation, shutdown, expected) in [
            (Ok(7), Ok(()), Ok(7)),
            (Ok(7), Err(close_error()), Err(ErrorCode::EngineFailed)),
            (Err(operation_error()), Ok(()), Err(ErrorCode::InvalidAudio)),
            (
                Err(operation_error()),
                Err(close_error()),
                Err(ErrorCode::InvalidAudio),
            ),
        ] {
            assert_eq!(
                complete_application(operation, shutdown).map_err(|error| error.code),
                expected
            );
        }
    }
}
