pub mod contracts;
pub mod nodes;
use crate::{
    core::configuration::RecordingSettings,
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::{ExecutionContext, RunEvent, StageStatus},
    speech::contracts::{RecordingRequest, RecordingTranscriber, SpeechRecognizer},
};
use async_trait::async_trait;
use contracts::{DiarizedTranscript, RecordingNode, SpeakerDiarizer};
use nodes::{
    diarize_speakers::diarize_speakers,
    inspect_audio::{InspectAudioInput, inspect_audio},
    prepare_utterances::{PrepareUtterancesInput, prepare_utterances},
    transcribe_utterances::{TranscribeUtterancesInput, transcribe_utterances},
};
use std::{future::Future, sync::Arc};

pub struct RecordingWorkflow {
    pub recognizer: Arc<dyn SpeechRecognizer>,
    pub diarizer: Arc<dyn SpeakerDiarizer>,
    pub settings: RecordingSettings,
}
#[async_trait]
impl RecordingTranscriber for RecordingWorkflow {
    async fn transcribe_recording(
        &self,
        request: RecordingRequest,
        context: &ExecutionContext,
    ) -> Result<DiarizedTranscript> {
        let input = InspectAudioInput {
            path: request.audio_path,
            settings: self.settings.clone(),
        };
        let audio = stage(
            RecordingNode::InspectAudio,
            context,
            blocking(move || inspect_audio(input), context),
        )
        .await?;
        let timeline = stage(
            RecordingNode::DiarizeSpeakers,
            context,
            diarize_speakers(audio.info.clone(), self.diarizer.as_ref(), context),
        )
        .await?;
        let planning_context = context.clone();
        let plan = stage(
            RecordingNode::PrepareUtterances,
            context,
            blocking(
                move || {
                    prepare_utterances(
                        PrepareUtterancesInput { audio, timeline },
                        &planning_context,
                    )
                },
                context,
            ),
        )
        .await?;
        stage(
            RecordingNode::TranscribeUtterances,
            context,
            transcribe_utterances(
                TranscribeUtterancesInput {
                    plan,
                    language: request.language,
                },
                self.recognizer.as_ref(),
                context,
            ),
        )
        .await
    }
}
/// Файловая задача остаётся принадлежащей вызову, в том числе при штатной отмене.
pub async fn blocking<T: Send + 'static>(
    operation: impl FnOnce() -> Result<T> + Send + 'static,
    context: &ExecutionContext,
) -> Result<T> {
    context.check()?;
    let mut work = tokio::task::spawn_blocking(operation);
    let result = context
        .run(async {
            (&mut work).await.map_err(|e| {
                CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка обработки WAV", e)
            })?
        })
        .await;
    if result.is_err() && !work.is_finished() {
        match work.await {
            Ok(_) => {}
            Err(error) => tracing::error!(error=?error,"Ошибка завершения обработки WAV"),
        }
    }
    result
}
async fn stage<T>(
    node: RecordingNode,
    context: &ExecutionContext,
    operation: impl Future<Output = Result<T>>,
) -> Result<T> {
    context.check()?;
    context
        .events
        .publish(RunEvent::Stage {
            run_id: context.run_id,
            node: node.id().into(),
            status: StageStatus::Started,
        })
        .await?;
    let mut guard = StageGuard {
        context,
        node,
        finished: false,
    };
    let result = operation.await;
    let status = match &result {
        Ok(_) => StageStatus::Completed,
        Err(e) if e.code == ErrorCode::Cancelled => StageStatus::Cancelled,
        Err(_) => StageStatus::Failed,
    };
    let delivered = context
        .events
        .publish(RunEvent::Stage {
            run_id: context.run_id,
            node: node.id().into(),
            status,
        })
        .await;
    guard.finished = true;
    if let Err(error) = delivered {
        if result.is_ok() {
            return Err(error);
        }
        tracing::error!(error=?error,"Ошибка публикации стадии");
    }
    result
}
struct StageGuard<'a> {
    context: &'a ExecutionContext,
    node: RecordingNode,
    finished: bool,
}
impl Drop for StageGuard<'_> {
    fn drop(&mut self) {
        if !self.finished {
            self.context.events.publish_on_drop(RunEvent::Stage {
                run_id: self.context.run_id,
                node: self.node.id().into(),
                status: StageStatus::Cancelled,
            });
        }
    }
}
