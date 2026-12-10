use crate::{
    agents::definition::AgentDefinition,
    error::{CoreError, ErrorCode, Result},
    runtime::{contracts::ExecutionContext, ports::ExecutableAgent},
    speech::contracts::{RecordingRequest, RecordingTranscriber, SpeechLanguage},
};
use serde::{Deserialize, Serialize};
use std::sync::Arc;
pub const TRANSCRIBE_AGENT_ID: &str = "transcribe";
fn russian() -> Option<SpeechLanguage> {
    Some(SpeechLanguage::Ru)
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TranscribeInput {
    pub audio_path: String,
    #[serde(default = "russian")]
    pub language: Option<SpeechLanguage>,
}
pub fn transcription_definition(
    transcriber: Arc<dyn RecordingTranscriber>,
) -> Result<Arc<dyn ExecutableAgent>> {
    let definition = AgentDefinition::new(
        TRANSCRIBE_AGENT_ID,
        "Распознавание речи",
        move |input: TranscribeInput, context: ExecutionContext| {
            let transcriber = transcriber.clone();
            async move {
                if input.audio_path.is_empty() {
                    return Err(CoreError::new(
                        ErrorCode::InvalidInput,
                        "Путь аудио не должен быть пустым",
                    ));
                }
                context.check()?;
                context.progress("Распознавание речи").await?;
                let result = transcriber
                    .transcribe_recording(
                        RecordingRequest {
                            audio_path: input.audio_path.into(),
                            language: input.language,
                        },
                        &context,
                    )
                    .await;
                result.map_err(|e| {
                    if !matches!(
                        e.code,
                        ErrorCode::InvalidAudio
                            | ErrorCode::UnsupportedAudio
                            | ErrorCode::UnsupportedLanguage
                            | ErrorCode::AudioLimitExceeded
                            | ErrorCode::ModelUnavailable
                            | ErrorCode::EngineFailed
                            | ErrorCode::EngineTimeout
                    ) {
                        return e;
                    }
                    let code = if matches!(
                        e.code,
                        ErrorCode::InvalidAudio
                            | ErrorCode::UnsupportedAudio
                            | ErrorCode::AudioLimitExceeded
                    ) {
                        ErrorCode::InvalidInput
                    } else {
                        tracing::error!(error=?e,"Ошибка STT");
                        ErrorCode::AgentFailed
                    };
                    CoreError::caused_by(code, e.message.clone(), e)
                })
            }
        },
    )?;
    Ok(Arc::new(definition))
}
