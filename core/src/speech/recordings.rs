use crate::{
    core::configuration::RecordingSettings,
    error::{CoreError, ErrorCode, Result},
    speech::{
        audio::{AudioLimits, pcm_level, pcm_to_wav, read_wav, validate_spec, wav_error},
        contracts::{PCM_BYTES_PER_SECOND, SAMPLE_RATE, SAMPLE_WIDTH, WAV_HEADER_BYTES, WavAudio},
    },
};
use std::{fs::File, io::BufReader, path::Path};
const PAUSE_FRAME_SECONDS: f64 = 0.02;
const PAUSE_SEARCH_SECONDS: usize = 5;
const MIN_PAUSE_SECONDS: f64 = 0.3;
const PAUSE_LEVEL: f64 = 0.001;

pub fn pause_boundary(samples: &[u8]) -> usize {
    let frame_bytes = (PAUSE_FRAME_SECONDS * PCM_BYTES_PER_SECOND as f64) as usize;
    let start = samples
        .len()
        .saturating_sub(PAUSE_SEARCH_SECONDS * PCM_BYTES_PER_SECOND);
    let mut silence = 0;
    let mut boundary = samples.len();
    for offset in (start..=samples.len().saturating_sub(frame_bytes)).step_by(frame_bytes) {
        if offset + frame_bytes > samples.len() {
            break;
        }
        if pcm_level(&samples[offset..offset + frame_bytes]) <= PAUSE_LEVEL {
            silence += frame_bytes;
            if silence as f64 >= MIN_PAUSE_SECONDS * PCM_BYTES_PER_SECOND as f64 {
                boundary = offset + frame_bytes;
            }
        } else {
            silence = 0;
        }
    }
    boundary
}
pub struct PreparedAudio {
    reader: hound::WavReader<BufReader<File>>,
    pub info: super::recording_workflow::contracts::AudioInfo,
    pub total: u32,
    pub window: u32,
    snapshot: Option<WavAudio>,
}
impl PreparedAudio {
    pub fn open(path: &Path, settings: &RecordingSettings) -> Result<Self> {
        let metadata = std::fs::metadata(path).map_err(|e| {
            CoreError::caused_by(
                ErrorCode::InvalidAudio,
                "Не удалось прочитать WAV-запись",
                e,
            )
        })?;
        if !metadata.is_file() {
            return Err(CoreError::new(
                ErrorCode::InvalidAudio,
                "Нужен обычный аудиофайл",
            ));
        }
        if metadata.len() > settings.recording.max_bytes {
            return Err(CoreError::new(
                ErrorCode::AudioLimitExceeded,
                "Превышен размер записи",
            ));
        }
        let reader = hound::WavReader::open(path).map_err(wav_error)?;
        validate_spec(reader.spec())?;
        let total = reader.duration();
        if total == 0 {
            return Err(CoreError::new(ErrorCode::InvalidAudio, "Запись пуста"));
        }
        if f64::from(total) / f64::from(SAMPLE_RATE) > settings.recording.max_duration_seconds
            || total > super::recording_workflow::contracts::MAX_RECORDING_SECONDS * SAMPLE_RATE
        {
            return Err(CoreError::new(
                ErrorCode::AudioLimitExceeded,
                "Превышена длительность записи",
            ));
        }
        let window = (settings
            .recording
            .chunk_seconds
            .min(settings.max_duration_seconds)
            * f64::from(SAMPLE_RATE)) as u32;
        let window = window.min(
            settings
                .max_audio_bytes
                .saturating_sub(WAV_HEADER_BYTES as u64)
                .saturating_div(SAMPLE_WIDTH as u64)
                .min(u64::from(u32::MAX)) as u32,
        );
        if window == 0 {
            return Err(CoreError::new(
                ErrorCode::AudioLimitExceeded,
                "Лимит окна слишком мал для WAV",
            ));
        }
        let snapshot = if total <= window && metadata.len() <= settings.max_audio_bytes {
            Some(read_wav(
                path,
                &AudioLimits {
                    max_bytes: settings.max_audio_bytes,
                    max_duration_seconds: f64::from(window) / f64::from(SAMPLE_RATE),
                },
            )?)
        } else {
            None
        };
        Ok(Self {
            snapshot,
            reader,
            info: super::recording_workflow::contracts::AudioInfo {
                path: path.to_owned(),
                duration_seconds: f64::from(total) / f64::from(SAMPLE_RATE),
            },
            total,
            window,
        })
    }
    pub fn read(&mut self, start: u32, end: u32) -> Result<WavAudio> {
        if start >= end || end > self.total || end - start > self.window {
            return Err(CoreError::new(
                ErrorCode::InvalidAudio,
                "Недопустимый диапазон WAV",
            ));
        }
        if start == 0
            && end == self.total
            && let Some(audio) = self.snapshot.take()
        {
            return Ok(audio);
        }
        self.reader
            .seek(start)
            .map_err(|e| CoreError::caused_by(ErrorCode::InvalidAudio, "Ошибка позиции WAV", e))?;
        let count = end - start;
        let mut bytes = Vec::with_capacity(count as usize * SAMPLE_WIDTH);
        for sample in self.reader.samples::<i16>().take(count as usize) {
            bytes.extend_from_slice(&sample.map_err(wav_error)?.to_le_bytes());
        }
        if bytes.len() != count as usize * SAMPLE_WIDTH {
            return Err(CoreError::new(
                ErrorCode::InvalidAudio,
                "Запись содержит неполные данные",
            ));
        }
        pcm_to_wav(&bytes)
    }
}
