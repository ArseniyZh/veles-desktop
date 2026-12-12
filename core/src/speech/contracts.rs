use crate::{
    error::{CoreError, ErrorCode, Result},
    models::contracts::ModelConnection,
    runtime::contracts::ExecutionContext,
};
use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use std::{path::PathBuf, sync::Arc};
use tokio::sync::mpsc;
use uuid::Uuid;
pub const SAMPLE_RATE: u32 = 16000;
pub const SAMPLE_WIDTH: usize = std::mem::size_of::<i16>();
pub const PCM_FULL_SCALE: f64 = 32768.;
pub const PCM_BYTES_PER_SECOND: usize = SAMPLE_RATE as usize * SAMPLE_WIDTH;
pub const WAV_HEADER_BYTES: usize = 44;
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SpeechLanguage {
    #[default]
    Ru,
    En,
}
impl SpeechLanguage {
    pub fn code(self) -> &'static str {
        match self {
            Self::Ru => "ru",
            Self::En => "en",
        }
    }
}
#[derive(Debug, Clone)]
pub struct WavAudio {
    pub content: Vec<u8>,
    pub duration_seconds: f64,
    pub silent: bool,
}
#[derive(Debug, Clone)]
pub struct RecognitionRequest {
    pub audio: WavAudio,
    pub language: Option<SpeechLanguage>,
}
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "lowercase")]
pub enum Timing {
    #[default]
    Model,
    Chunk,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TranscriptSegment {
    pub start_seconds: f64,
    pub end_seconds: f64,
    pub text: String,
    #[serde(default)]
    pub timing: Timing,
}
impl TranscriptSegment {
    pub fn validate(&self) -> Result<()> {
        if !self.start_seconds.is_finite()
            || !self.end_seconds.is_finite()
            || self.start_seconds < 0.
            || self.end_seconds < self.start_seconds
        {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Некорректный интервал сегмента",
            ));
        }
        Ok(())
    }
}
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Transcript {
    pub text: String,
    #[serde(default)]
    pub segments: Vec<TranscriptSegment>,
}
#[derive(Debug, Clone)]
pub struct RecordingRequest {
    pub audio_path: PathBuf,
    pub language: Option<SpeechLanguage>,
}
#[derive(Debug, Clone)]
pub struct PcmChunk {
    pub sequence: u64,
    pub samples: Vec<u8>,
}
pub type PcmReceiver = mpsc::Receiver<Result<PcmChunk>>;
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum SpeechStreamEvent {
    Started {
        session_id: Uuid,
    },
    Partial {
        session_id: Uuid,
        utterance_id: u64,
        revision: u64,
        segment: TranscriptSegment,
    },
    Final {
        session_id: Uuid,
        utterance_id: u64,
        revision: u64,
        segment: TranscriptSegment,
    },
    Ended {
        session_id: Uuid,
        status: StreamStatus,
    },
    Failed {
        session_id: Uuid,
        code: ErrorCode,
        message: String,
    },
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum StreamStatus {
    Completed,
    Cancelled,
}
#[async_trait]
pub trait SpeechRecognizer: ModelConnection {
    async fn prepare(&self, context: &ExecutionContext) -> Result<()>;
    async fn transcribe(
        &self,
        request: RecognitionRequest,
        context: &ExecutionContext,
    ) -> Result<Transcript>;
}
#[async_trait]
pub trait RecordingTranscriber: Send + Sync {
    async fn transcribe_recording(
        &self,
        request: RecordingRequest,
        context: &ExecutionContext,
    ) -> Result<super::recording_workflow::contracts::DiarizedTranscript>;
}
#[async_trait]
pub trait StreamEventSink: Send + Sync {
    async fn publish(&self, event: SpeechStreamEvent) -> Result<()>;
}
#[async_trait]
pub trait StreamingRecognizer: Send + Sync {
    async fn prepare(&self, context: &ExecutionContext) -> Result<()>;
    async fn recognize_stream(
        &self,
        audio: PcmReceiver,
        language: Option<SpeechLanguage>,
        events: Arc<dyn StreamEventSink>,
        context: &ExecutionContext,
    ) -> Result<()>;
}
#[derive(Default)]
pub struct SpeechServices {
    pub recordings: Option<Arc<dyn RecordingTranscriber>>,
    pub streaming: Option<Arc<dyn StreamingRecognizer>>,
}
