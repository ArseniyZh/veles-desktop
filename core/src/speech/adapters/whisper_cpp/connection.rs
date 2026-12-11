use crate::{
    core::configuration::EngineSettings,
    error::{CoreError, ErrorCode, Result},
    models::contracts::{ModelConnection, ModelReference},
    runtime::contracts::ExecutionContext,
    speech::{
        adapters::process::{self, ProcessOutput},
        contracts::{RecognitionRequest, SpeechRecognizer, Timing, Transcript, TranscriptSegment},
    },
};
use async_trait::async_trait;
use futures_util::StreamExt;
use reqwest::{
    Client,
    multipart::{Form, Part},
};
use serde::Deserialize;
use std::{
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
use tokio::{process::Child, sync::Mutex};
const RESPONSE_LIMIT: usize = 1024 * 1024;
struct Server {
    aborted: bool,
    child: Child,
    url: String,
}
impl process::ChildOwner for Server {
    fn mark_aborted(&mut self) {
        self.aborted = true;
    }
    fn child_mut(&mut self) -> &mut Child {
        &mut self.child
    }
}
pub struct WhisperCppConnection {
    reference: ModelReference,
    settings: EngineSettings,
    client: Client,
    server: Mutex<Option<Server>>,
    closed: AtomicBool,
}
#[derive(Deserialize)]
struct Reply {
    text: String,
    #[serde(default)]
    segments: Vec<Segment>,
}
#[derive(Deserialize)]
struct Segment {
    start: f64,
    end: f64,
    text: String,
}
impl WhisperCppConnection {
    pub fn new(settings: EngineSettings) -> Result<Self> {
        let client = Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs_f64(settings.request_timeout_seconds))
            .build()
            .map_err(http_error)?;
        Ok(Self {
            reference: ModelReference::new("whisper.cpp", settings.model_id.clone())?,
            settings,
            client,
            server: Mutex::new(None),
            closed: AtomicBool::new(false),
        })
    }
    async fn ensure_started(&self, state: &mut Option<Server>) -> Result<()> {
        if state.as_ref().is_some_and(|owner| owner.aborted)
            && let Some(mut server) = state.take()
        {
            process::stop(&mut server.child, self.settings.shutdown_timeout_seconds).await?;
        }
        if let Some(server) = state.as_mut()
            && server
                .child
                .try_wait()
                .map_err(|e| {
                    CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка процесса Whisper", e)
                })?
                .is_none()
        {
            return Ok(());
        }
        *state = None;
        let executable = self.settings.executable.as_ref().ok_or_else(|| {
            CoreError::new(ErrorCode::ModelUnavailable, "Не задан whisper-server")
        })?;
        let model_path = self.settings.model_path.as_ref().ok_or_else(|| {
            CoreError::new(ErrorCode::Configuration, "Не задан файл модели Whisper")
        })?;
        let metadata = tokio::fs::metadata(model_path).await.map_err(|error| {
            CoreError::caused_by(
                ErrorCode::ModelUnavailable,
                "Не удалось прочитать локальные веса STT-модели",
                error,
            )
        })?;
        if !metadata.is_file() || metadata.len() == 0 {
            return Err(CoreError::new(
                ErrorCode::ModelUnavailable,
                "Локальные веса STT-модели недоступны",
            ));
        }
        let reservation = std::net::TcpListener::bind(("127.0.0.1", 0)).map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Нет порта для Whisper", e)
        })?;
        let port = reservation
            .local_addr()
            .map_err(|e| CoreError::caused_by(ErrorCode::EngineFailed, "Нет порта для Whisper", e))?
            .port();
        drop(reservation);
        let args = vec![
            "--model".into(),
            model_path.to_string_lossy().into(),
            "--host".into(),
            "127.0.0.1".into(),
            "--port".into(),
            port.to_string(),
            "--threads".into(),
            self.settings.threads.to_string(),
            "--language".into(),
            "auto".into(),
        ];
        *state = Some(Server {
            aborted: false,
            child: process::spawn(executable, &args, ProcessOutput::Discard)?,
            url: format!("http://127.0.0.1:{port}"),
        });
        let server = state
            .as_mut()
            .ok_or_else(|| CoreError::new(ErrorCode::EngineFailed, "Нет процесса Whisper"))?;
        let ready = async {
            loop {
                if server
                    .child
                    .try_wait()
                    .map_err(|e| {
                        CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка Whisper", e)
                    })?
                    .is_some()
                {
                    return Err(CoreError::new(
                        ErrorCode::ModelUnavailable,
                        "Whisper завершился при загрузке модели; причина в логах Core",
                    ));
                }
                if self
                    .client
                    .get(format!("{}/health", server.url))
                    .timeout(Duration::from_millis(500))
                    .send()
                    .await
                    .is_ok_and(|r| r.status().as_u16() == 200)
                {
                    return Ok(());
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        };
        tokio::time::timeout(
            Duration::from_secs_f64(self.settings.startup_timeout_seconds),
            ready,
        )
        .await
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::EngineTimeout,
                "Истекло время подготовки Whisper",
                e,
            )
        })?
    }
    async fn request(&self, server: &Server, request: RecognitionRequest) -> Result<Transcript> {
        let mut form = Form::new().part(
            "file",
            Part::bytes(request.audio.content)
                .file_name("audio.wav")
                .mime_str("audio/wav")
                .map_err(http_error)?,
        );
        for (key, value) in [
            (
                "language",
                request.language.map(|l| l.code()).unwrap_or("auto"),
            ),
            ("response_format", "verbose_json"),
            ("token_timestamps", "false"),
            ("no_language_probabilities", "true"),
            ("translate", "false"),
            ("temperature", "0"),
            ("temperature_inc", "0"),
        ] {
            form = form.text(key, value.to_owned());
        }
        let response = self
            .client
            .post(format!("{}/inference", server.url))
            .multipart(form)
            .send()
            .await
            .map_err(http_error)?
            .error_for_status()
            .map_err(http_error)?;
        let mut stream = response.bytes_stream();
        let mut bytes = Vec::new();
        while let Some(chunk) = stream.next().await {
            bytes.extend_from_slice(&chunk.map_err(http_error)?);
            if bytes.len() > RESPONSE_LIMIT {
                return Err(CoreError::new(
                    ErrorCode::EngineFailed,
                    "Слишком большой ответ STT-движка",
                ));
            }
        }
        let reply: Reply = serde_json::from_slice(&bytes).map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Некорректный ответ STT-движка", e)
        })?;
        let mut segments = Vec::new();
        for s in reply.segments {
            if !s.start.is_finite() || !s.end.is_finite() || s.start < 0. || s.end < s.start {
                return Err(CoreError::new(
                    ErrorCode::EngineFailed,
                    "Некорректный интервал Whisper",
                ));
            }
            if !s.text.trim().is_empty() {
                segments.push(TranscriptSegment {
                    start_seconds: s.start.min(request.audio.duration_seconds),
                    end_seconds: s.end.min(request.audio.duration_seconds),
                    text: s.text.trim().into(),
                    timing: Timing::Model,
                });
            }
        }
        Ok(Transcript {
            text: reply.text.trim().into(),
            segments,
        })
    }
    async fn execute(
        &self,
        request: Option<RecognitionRequest>,
        context: &ExecutionContext,
    ) -> Result<Transcript> {
        let guard = context.run(async { Ok(self.server.lock().await) }).await?;
        let mut state = process::KillOnCancel::new(guard);
        if self.closed.load(Ordering::Acquire) {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Подключение STT уже закрыто",
            ));
        }
        let result = context
            .run(async {
                self.ensure_started(&mut state).await?;
                if let Some(request) = request {
                    self.request(
                        state.as_ref().ok_or_else(|| {
                            CoreError::new(ErrorCode::EngineFailed, "Нет Whisper")
                        })?,
                        request,
                    )
                    .await
                } else {
                    Ok(Transcript::default())
                }
            })
            .await;
        if result.is_err()
            && let Some(mut server) = state.take()
            && let Err(error) =
                process::stop(&mut server.child, self.settings.shutdown_timeout_seconds).await
        {
            tracing::error!(error=?error,"Ошибка закрытия Whisper");
        }
        state.disarm();
        result
    }
}
fn http_error(e: reqwest::Error) -> CoreError {
    CoreError::caused_by(
        if e.is_timeout() {
            ErrorCode::EngineTimeout
        } else {
            ErrorCode::EngineFailed
        },
        "Ошибка связи с локальным STT-движком",
        e,
    )
}
#[async_trait]
impl ModelConnection for WhisperCppConnection {
    fn reference(&self) -> &ModelReference {
        &self.reference
    }
    async fn close(&self) -> Result<()> {
        self.closed.store(true, Ordering::Release);
        if let Some(mut server) = self.server.lock().await.take() {
            process::stop(&mut server.child, self.settings.shutdown_timeout_seconds).await?;
        }
        Ok(())
    }
}
#[async_trait]
impl SpeechRecognizer for WhisperCppConnection {
    async fn prepare(&self, context: &ExecutionContext) -> Result<()> {
        self.execute(None, context).await.map(|_| ())
    }
    async fn transcribe(
        &self,
        request: RecognitionRequest,
        context: &ExecutionContext,
    ) -> Result<Transcript> {
        self.execute(Some(request), context).await
    }
}
