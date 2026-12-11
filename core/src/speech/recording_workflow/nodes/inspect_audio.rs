use crate::{
    core::configuration::RecordingSettings, error::Result, speech::recordings::PreparedAudio,
};
use std::path::PathBuf;

pub struct InspectAudioInput {
    pub path: PathBuf,
    pub settings: RecordingSettings,
}
pub fn inspect_audio(input: InspectAudioInput) -> Result<PreparedAudio> {
    PreparedAudio::open(&input.path, &input.settings)
}
