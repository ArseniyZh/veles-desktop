pub mod assets;
pub mod worker;

use crate::{
    core::configuration::{DiarizationSettings, EngineSettings},
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::{
        adapters::process::{self, ProcessOutput},
        recording_workflow::contracts::{AudioInfo, SpeakerDiarizer, SpeakerTimeline},
    },
};
use async_trait::async_trait;
use tokio::{
    io::{AsyncReadExt, BufReader},
    process::{Child, ChildStdout},
    sync::Mutex,
};
const REPLY_LIMIT: u64 = 16 * 1024 * 1024;
struct Worker {
    child: Child,
    output: BufReader<ChildStdout>,
}
impl process::ChildOwner for Worker {
    fn mark_aborted(&mut self) {}
    fn child_mut(&mut self) -> &mut Child {
        &mut self.child
    }
}
pub struct SherpaDiarizer {
    settings: EngineSettings,
    models: DiarizationSettings,
    worker: Mutex<Option<Worker>>,
}
impl SherpaDiarizer {
    pub fn new(settings: EngineSettings, models: DiarizationSettings) -> Self {
        Self {
            settings,
            models,
            worker: Mutex::new(None),
        }
    }
}
#[async_trait]
impl SpeakerDiarizer for SherpaDiarizer {
    async fn diarize(
        &self,
        audio: AudioInfo,
        context: &ExecutionContext,
    ) -> Result<SpeakerTimeline> {
        let guard = context.run(async { Ok(self.worker.lock().await) }).await?;
        let mut state = process::KillOnCancel::new(guard);
        if let Some(mut previous) = state.take() {
            process::stop(&mut previous.child, self.settings.shutdown_timeout_seconds).await?;
        }
        let result = context
            .run(async {
                let models = if let (Some(segmentation), Some(embedding)) = (
                    &self.models.segmentation_model,
                    &self.models.embedding_model,
                ) {
                    assets::DiarizationModels {
                        segmentation: segmentation.clone(),
                        embedding: embedding.clone(),
                    }
                } else {
                    assets::prepare_models(&context.cancellation).await?
                };
                let executable = std::env::current_exe().map_err(|e| {
                    CoreError::caused_by(ErrorCode::ModelUnavailable, "Не найден Core worker", e)
                })?;
                let args = vec![
                    "diarization-worker".into(),
                    "--audio-path".into(),
                    audio.path.to_string_lossy().into(),
                    "--segmentation".into(),
                    models.segmentation.to_string_lossy().into(),
                    "--embedding".into(),
                    models.embedding.to_string_lossy().into(),
                    "--threads".into(),
                    self.settings.threads.to_string(),
                    "--parent-pid".into(),
                    std::process::id().to_string(),
                ];
                let mut child = process::spawn(&executable, &args, ProcessOutput::Pipe)?;
                drop(child.stdin.take());
                let output = child.stdout.take().ok_or_else(|| {
                    CoreError::new(ErrorCode::EngineFailed, "Нет stdout диаризатора")
                })?;
                *state = Some(Worker {
                    child,
                    output: BufReader::new(output),
                });
                let worker = state.as_mut().ok_or_else(|| {
                    CoreError::new(ErrorCode::EngineFailed, "Нет процесса диаризации")
                })?;
                let mut reply = Vec::new();
                (&mut worker.output)
                    .take(REPLY_LIMIT + 1)
                    .read_to_end(&mut reply)
                    .await
                    .map_err(ipc_error)?;
                if reply.len() as u64 > REPLY_LIMIT {
                    return Err(CoreError::new(
                        ErrorCode::EngineFailed,
                        "Слишком большой ответ диаризатора",
                    ));
                }
                let status = worker.child.wait().await.map_err(ipc_error)?;
                if !status.success() {
                    return Err(CoreError::new(
                        ErrorCode::EngineFailed,
                        "Диаризатор завершился с ошибкой; причина в логах Core",
                    ));
                }
                serde_json::from_slice(&reply).map_err(|e| {
                    CoreError::caused_by(
                        ErrorCode::EngineFailed,
                        "Некорректный ответ диаризатора",
                        e,
                    )
                })
            })
            .await;
        if let Some(mut worker) = state.take() {
            let closed =
                process::stop(&mut worker.child, self.settings.shutdown_timeout_seconds).await;
            if let Err(error) = closed {
                if result.is_ok() {
                    return Err(error);
                }
                tracing::error!(error=?error,"Ошибка закрытия диаризатора");
            }
        }
        state.disarm();
        result
    }
    async fn close(&self) -> Result<()> {
        if let Some(mut worker) = self.worker.lock().await.take() {
            process::stop(&mut worker.child, self.settings.shutdown_timeout_seconds).await?;
        }
        Ok(())
    }
}
fn ipc_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Ошибка связи с диаризатором",
        error,
    )
}
