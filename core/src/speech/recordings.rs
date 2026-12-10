use crate::{
    core::configuration::RecordingSettings,
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::{
        audio::{AudioLimits, pcm_level, pcm_to_wav, read_wav, validate_spec, wav_error},
        contracts::{
            PCM_BYTES_PER_SECOND, RecognitionRequest, RecordingRequest, RecordingTranscriber,
            SAMPLE_RATE, SAMPLE_WIDTH, SpeechRecognizer, Timing, Transcript, TranscriptSegment,
            WAV_HEADER_BYTES, WavAudio,
        },
    },
};
use async_trait::async_trait;
use std::{fs::File, io::BufReader, path::Path, sync::Arc};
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
struct RecordingReader {
    reader: hound::WavReader<BufReader<File>>,
    position: u32,
    total: u32,
    window: u32,
    snapshot: Option<WavAudio>,
}
impl RecordingReader {
    fn open(path: &Path, settings: &RecordingSettings) -> Result<Self> {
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
        if f64::from(total) / f64::from(SAMPLE_RATE) > settings.recording.max_duration_seconds {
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
            position: 0,
            total,
            window,
        })
    }
    fn next_window(&mut self) -> Result<Option<(f64, WavAudio)>> {
        if let Some(snapshot) = self.snapshot.take() {
            self.position = self.total;
            return Ok(Some((0., snapshot)));
        }
        if self.position >= self.total {
            return Ok(None);
        }
        self.reader
            .seek(self.position)
            .map_err(|e| CoreError::caused_by(ErrorCode::InvalidAudio, "Ошибка позиции WAV", e))?;
        let count = self.window.min(self.total - self.position);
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
        let boundary = if count == self.window {
            pause_boundary(&bytes)
        } else {
            bytes.len()
        };
        let offset = f64::from(self.position) / f64::from(SAMPLE_RATE);
        self.position += (boundary / SAMPLE_WIDTH) as u32;
        Ok(Some((offset, pcm_to_wav(&bytes[..boundary])?)))
    }
}
/// Ожидание отменяется, но владение файлом остаётся у читающей задачи до её завершения.
async fn next_window(
    reader: RecordingReader,
    context: &ExecutionContext,
) -> Result<(RecordingReader, Option<(f64, WavAudio)>)> {
    let mut reading = tokio::task::spawn_blocking(move || {
        let mut reader = reader;
        let chunk = reader.next_window();
        (reader, chunk)
    });
    let result = context
        .run(async {
            (&mut reading).await.map_err(|e| {
                CoreError::caused_by(ErrorCode::InvalidAudio, "Ошибка чтения аудио", e)
            })
        })
        .await;
    match result {
        Ok((reader, chunk)) => Ok((reader, chunk?)),
        Err(error) => {
            if !reading.is_finished() {
                let _completed = reading.await;
            }
            Err(error)
        }
    }
}
pub struct ChunkedRecordingTranscriber {
    pub recognizer: Arc<dyn SpeechRecognizer>,
    pub settings: RecordingSettings,
}
#[async_trait]
impl RecordingTranscriber for ChunkedRecordingTranscriber {
    async fn transcribe_recording(
        &self,
        request: RecordingRequest,
        context: &ExecutionContext,
    ) -> Result<Transcript> {
        context.check()?;
        let path = request.audio_path;
        let settings = self.settings.clone();
        let mut opening =
            tokio::task::spawn_blocking(move || RecordingReader::open(&path, &settings));
        let result = context
            .run(async {
                (&mut opening).await.map_err(|e| {
                    CoreError::caused_by(ErrorCode::InvalidAudio, "Ошибка открытия записи", e)
                })?
            })
            .await;
        let mut reader = match result {
            Ok(reader) => reader,
            Err(error) => {
                if !opening.is_finished() {
                    let _completed = opening.await;
                }
                return Err(error);
            }
        };
        let mut texts = Vec::new();
        let mut segments = Vec::new();
        loop {
            let (next, chunk) = next_window(reader, context).await?;
            reader = next;
            let Some((offset, audio)) = chunk else {
                break;
            };
            context.check()?;
            if audio.silent {
                continue;
            }
            let duration = audio.duration_seconds;
            let result = context
                .run(self.recognizer.transcribe(
                    RecognitionRequest {
                        audio,
                        language: request.language,
                    },
                    context,
                ))
                .await?;
            let text = result.text.trim();
            if !text.is_empty() {
                texts.push(text.to_owned());
                let relative = if result.segments.is_empty() {
                    vec![TranscriptSegment {
                        start_seconds: 0.,
                        end_seconds: duration,
                        text: text.into(),
                        timing: Timing::Chunk,
                    }]
                } else {
                    result.segments
                };
                for mut segment in relative {
                    segment.validate()?;
                    segment.start_seconds += offset;
                    segment.end_seconds += offset;
                    segments.push(segment);
                }
            }
            context
                .progress(format!("Обработано {:.1} с записи", offset + duration))
                .await?;
        }
        context.check()?;
        Ok(Transcript {
            text: texts.join("\n"),
            segments,
        })
    }
}
