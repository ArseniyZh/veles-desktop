use crate::{error::Result, runtime::contracts::ExecutionContext, speech::contracts::Timing};
use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
pub const MAX_RECORDING_SECONDS: u32 = 7200;

#[derive(Debug, Clone)]
pub struct AudioInfo {
    pub path: PathBuf,
    pub duration_seconds: f64,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SpeakerInterval {
    pub start_seconds: f64,
    pub end_seconds: f64,
    pub speaker_id: u32,
}
#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SpeakerTimeline {
    pub intervals: Vec<SpeakerInterval>,
}
#[async_trait]
pub trait SpeakerDiarizer: Send + Sync {
    async fn diarize(
        &self,
        audio: AudioInfo,
        context: &ExecutionContext,
    ) -> Result<SpeakerTimeline>;
    async fn close(&self) -> Result<()>;
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiarizedSegment {
    pub start_seconds: f64,
    pub end_seconds: f64,
    pub attribution: SpeechAttribution,
    pub text: String,
    pub timing: Timing,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum SpeechAttribution {
    Speaker { speaker_id: u32 },
    Overlap,
}
#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiarizedTranscript {
    pub text: String,
    pub segments: Vec<DiarizedSegment>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RecordingNode {
    InspectAudio,
    DiarizeSpeakers,
    PrepareUtterances,
    TranscribeUtterances,
}
impl RecordingNode {
    pub fn id(self) -> &'static str {
        match self {
            Self::InspectAudio => "inspect_audio",
            Self::DiarizeSpeakers => "diarize_speakers",
            Self::PrepareUtterances => "prepare_utterances",
            Self::TranscribeUtterances => "transcribe_utterances",
        }
    }
}
