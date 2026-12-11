use crate::{
    core::configuration::EngineSettings,
    error::{CoreError, ErrorCode, Result},
    models::contracts::{ModelConnection, ModelReference},
    runtime::contracts::ExecutionContext,
    speech::{
        adapters::process::{self, ProcessOutput},
        contracts::{
            RecognitionRequest, SpeechLanguage, SpeechRecognizer, Timing, Transcript,
            TranscriptSegment,
        },
    },
};
use async_trait::async_trait;
use std::{
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    process::{Child, ChildStdout},
    sync::Mutex,
};
pub const MAX_AUDIO_BYTES: usize = 32 * 1024 * 1024;
pub const REPLY_LIMIT: u64 = 1024 * 1024;
struct Worker {
    aborted: bool,
    child: Child,
    output: BufReader<ChildStdout>,
}
impl Worker {
    async fn stop(self, seconds: f64) -> Result<()> {
        let Self {
            mut child, output, ..
        } = self;
        drop(output);
        process::stop(&mut child, seconds).await
    }
}
impl process::ChildOwner for Worker {
    fn mark_aborted(&mut self) {
        self.aborted = true;
    }
    fn child_mut(&mut self) -> &mut Child {
        &mut self.child
    }
}
pub struct GigaAmConnection {
    reference: ModelReference,
    settings: EngineSettings,
    worker: Mutex<Option<Worker>>,
    closed: AtomicBool,
}
impl GigaAmConnection {
    pub fn new(settings: EngineSettings) -> Result<Self> {
        Ok(Self {
            reference: ModelReference::new("gigaam", settings.model_id.clone())?,
            settings,
            worker: Mutex::new(None),
            closed: AtomicBool::new(false),
        })
    }
    async fn read_reply(worker: &mut Worker) -> Result<Vec<u8>> {
        let mut reply = Vec::new();
        (&mut worker.output)
            .take(REPLY_LIMIT + 1)
            .read_until(b'\n', &mut reply)
            .await
            .map_err(|e| {
                CoreError::caused_by(
                    ErrorCode::EngineFailed,
                    "Ошибка связи с процессом GigaAM",
                    e,
                )
            })?;
        if reply.len() as u64 > REPLY_LIMIT || reply.last() != Some(&b'\n') {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Некорректный или оборванный ответ GigaAM; причина в логах Core",
            ));
        }
        Ok(reply)
    }
    async fn ensure_started(
        &self,
        state: &mut Option<Worker>,
        context: &ExecutionContext,
    ) -> Result<()> {
        if state.as_ref().is_some_and(|owner| owner.aborted)
            && let Some(worker) = state.take()
        {
            worker.stop(self.settings.shutdown_timeout_seconds).await?;
        }
        if let Some(worker) = state.as_mut()
            && worker
                .child
                .try_wait()
                .map_err(|e| {
                    CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка состояния GigaAM", e)
                })?
                .is_none()
        {
            return Ok(());
        }
        *state = None;
        let model_path = match &self.settings.model_path {
            Some(path) => path.clone(),
            None => super::assets::prepare_model(&context.cancellation).await?,
        };
        let metadata = tokio::fs::metadata(&model_path).await.map_err(|error| {
            CoreError::caused_by(
                ErrorCode::ModelUnavailable,
                "Не удалось прочитать каталог весов GigaAM",
                error,
            )
        })?;
        if !metadata.is_dir() {
            return Err(CoreError::new(
                ErrorCode::ModelUnavailable,
                "Каталог локальных весов GigaAM недоступен",
            ));
        }
        let executable = std::env::current_exe().map_err(|e| {
            CoreError::caused_by(ErrorCode::ModelUnavailable, "Не найден Core worker", e)
        })?;
        let args = vec![
            "gigaam-worker".into(),
            "--model-path".into(),
            model_path.to_string_lossy().into(),
            "--threads".into(),
            self.settings.threads.to_string(),
        ];
        let mut child = process::spawn(&executable, &args, ProcessOutput::Pipe)?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| CoreError::new(ErrorCode::EngineFailed, "Нет stdout worker"))?;
        *state = Some(Worker {
            aborted: false,
            child,
            output: BufReader::new(stdout),
        });
        let worker = state
            .as_mut()
            .ok_or_else(|| CoreError::new(ErrorCode::EngineFailed, "Нет процесса GigaAM"))?;
        let reply = tokio::time::timeout(
            Duration::from_secs_f64(self.settings.startup_timeout_seconds),
            Self::read_reply(worker),
        )
        .await
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::EngineTimeout,
                "Истекло время подготовки GigaAM",
                e,
            )
        })??;
        if reply != b"ready\n" {
            return Err(CoreError::new(
                ErrorCode::ModelUnavailable,
                "GigaAM не готов к работе",
            ));
        }
        Ok(())
    }
    async fn execute(
        &self,
        request: Option<RecognitionRequest>,
        context: &ExecutionContext,
    ) -> Result<Transcript> {
        let guard = context.run(async { Ok(self.worker.lock().await) }).await?;
        let mut state = process::KillOnCancel::new(guard);
        if self.closed.load(Ordering::Acquire) {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Подключение GigaAM закрыто",
            ));
        }
        let result = context
            .run(async {
                self.ensure_started(&mut state, context).await?;
                let Some(request) = request else {
                    return Ok(Transcript::default());
                };
                let worker = state.as_mut().ok_or_else(|| {
                    CoreError::new(ErrorCode::EngineFailed, "Нет процесса GigaAM")
                })?;
                let response = async {
                    let input = worker.child.stdin.as_mut().ok_or_else(|| {
                        CoreError::new(ErrorCode::EngineFailed, "Нет stdin worker")
                    })?;
                    input
                        .write_all(&(request.audio.content.len() as u32).to_be_bytes())
                        .await
                        .map_err(ipc_error)?;
                    input
                        .write_all(&request.audio.content)
                        .await
                        .map_err(ipc_error)?;
                    input.flush().await.map_err(ipc_error)?;
                    let reply = Self::read_reply(worker).await?;
                    let text: String = serde_json::from_slice(&reply).map_err(|e| {
                        CoreError::caused_by(
                            ErrorCode::EngineFailed,
                            "Некорректный ответ GigaAM",
                            e,
                        )
                    })?;
                    let text = text.trim().to_owned();
                    let segments = if text.is_empty() {
                        vec![]
                    } else {
                        vec![TranscriptSegment {
                            start_seconds: 0.,
                            end_seconds: request.audio.duration_seconds,
                            text: text.clone(),
                            timing: Timing::Chunk,
                        }]
                    };
                    Ok(Transcript { text, segments })
                };
                tokio::time::timeout(
                    Duration::from_secs_f64(self.settings.request_timeout_seconds),
                    response,
                )
                .await
                .map_err(|e| {
                    CoreError::caused_by(
                        ErrorCode::EngineTimeout,
                        "Истекло время ожидания GigaAM",
                        e,
                    )
                })?
            })
            .await;
        if result.is_err()
            && let Some(worker) = state.take()
            && let Err(error) = worker.stop(self.settings.shutdown_timeout_seconds).await
        {
            tracing::error!(error=?error,"Ошибка закрытия GigaAM");
        }
        state.disarm();
        result
    }
}
fn ipc_error(e: std::io::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Ошибка связи с процессом GigaAM",
        e,
    )
}
#[async_trait]
impl ModelConnection for GigaAmConnection {
    fn reference(&self) -> &ModelReference {
        &self.reference
    }
    async fn close(&self) -> Result<()> {
        self.closed.store(true, Ordering::Release);
        if let Some(worker) = self.worker.lock().await.take() {
            worker.stop(self.settings.shutdown_timeout_seconds).await?;
        }
        Ok(())
    }
}
#[async_trait]
impl SpeechRecognizer for GigaAmConnection {
    async fn prepare(&self, context: &ExecutionContext) -> Result<()> {
        self.execute(None, context).await.map(|_| ())
    }
    async fn transcribe(
        &self,
        request: RecognitionRequest,
        context: &ExecutionContext,
    ) -> Result<Transcript> {
        if request.language == Some(SpeechLanguage::En) {
            return Err(CoreError::new(
                ErrorCode::UnsupportedLanguage,
                "GigaAM-v3 поддерживает русский язык",
            ));
        }
        if request.audio.content.len() > MAX_AUDIO_BYTES {
            return Err(CoreError::new(
                ErrorCode::AudioLimitExceeded,
                "Слишком большое окно GigaAM",
            ));
        }
        self.execute(Some(request), context).await
    }
}
