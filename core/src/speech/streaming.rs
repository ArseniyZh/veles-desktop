use crate::{
    core::configuration::StreamingSettings,
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::{
        audio::{pcm_level, pcm_to_wav},
        contracts::{
            PCM_BYTES_PER_SECOND, PcmChunk, PcmReceiver, RecognitionRequest, SAMPLE_WIDTH,
            SpeechLanguage, SpeechRecognizer, SpeechStreamEvent, StreamEventSink, StreamStatus,
            StreamingRecognizer, Timing, TranscriptSegment,
        },
    },
};
use async_trait::async_trait;
use std::sync::Arc;
use uuid::Uuid;

#[derive(Default)]
struct UtteranceBuffer {
    pub samples: Vec<u8>,
    pub position_bytes: usize,
    pub start_bytes: usize,
    pub utterance_id: u64,
    pub revision: u64,
    silence_bytes: usize,
    partial_bytes: usize,
    previous_text: Option<String>,
    pre_roll: Vec<u8>,
}
impl UtteranceBuffer {
    pub fn append(&mut self, chunk: PcmChunk, limits: &StreamingSettings) {
        let quiet = pcm_level(&chunk.samples) <= limits.silence_threshold;
        let start = self.position_bytes;
        self.position_bytes += chunk.samples.len();
        if self.samples.is_empty() {
            if quiet {
                self.pre_roll.extend_from_slice(&chunk.samples);
                let keep = ((limits.max_chunk_seconds
                    * f64::from(crate::speech::contracts::SAMPLE_RATE))
                    as usize)
                    * SAMPLE_WIDTH;
                let discard = self.pre_roll.len().saturating_sub(keep);
                self.pre_roll.drain(..discard);
                return;
            }
            self.start_bytes = start - self.pre_roll.len();
            self.samples.append(&mut self.pre_roll);
        }
        self.samples.extend_from_slice(&chunk.samples);
        self.silence_bytes = if quiet {
            self.silence_bytes + chunk.samples.len()
        } else {
            0
        };
    }
    pub fn final_due(&self, limits: &StreamingSettings) -> bool {
        !self.samples.is_empty()
            && (self.silence_bytes as f64 >= limits.silence_seconds * PCM_BYTES_PER_SECOND as f64
                || self.samples.len() as f64 >= limits.window_seconds * PCM_BYTES_PER_SECOND as f64)
    }
    pub fn partial_due(&self, limits: &StreamingSettings) -> bool {
        (self.samples.len() - self.partial_bytes) as f64
            >= limits.partial_interval_seconds * PCM_BYTES_PER_SECOND as f64
    }
    fn segment(&self, text: String) -> TranscriptSegment {
        TranscriptSegment {
            start_seconds: self.start_bytes as f64 / PCM_BYTES_PER_SECOND as f64,
            end_seconds: (self.start_bytes + self.samples.len()) as f64
                / PCM_BYTES_PER_SECOND as f64,
            text,
            timing: Timing::Chunk,
        }
    }
    pub fn next_utterance(&mut self) {
        self.samples.clear();
        self.silence_bytes = 0;
        self.partial_bytes = 0;
        self.utterance_id += 1;
        self.revision = 0;
        self.previous_text = None;
        self.pre_roll.clear();
    }
}
pub struct WindowedStreamingRecognizer {
    pub recognizer: Arc<dyn SpeechRecognizer>,
    pub settings: StreamingSettings,
}
impl WindowedStreamingRecognizer {
    async fn recognize(
        &self,
        buffer: &UtteranceBuffer,
        language: Option<SpeechLanguage>,
        context: &ExecutionContext,
    ) -> Result<String> {
        context.check()?;
        let samples = buffer.samples.clone();
        let audio = tokio::task::spawn_blocking(move || pcm_to_wav(&samples))
            .await
            .map_err(|e| {
                CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось подготовить PCM", e)
            })??;
        Ok(context
            .run(
                self.recognizer
                    .transcribe(RecognitionRequest { audio, language }, context),
            )
            .await?
            .text
            .trim()
            .to_owned())
    }
    async fn final_event(
        &self,
        buffer: &mut UtteranceBuffer,
        session_id: Uuid,
        language: Option<SpeechLanguage>,
        context: &ExecutionContext,
    ) -> Result<SpeechStreamEvent> {
        let text = self.recognize(buffer, language, context).await?;
        buffer.revision += 1;
        Ok(SpeechStreamEvent::Final {
            session_id,
            utterance_id: buffer.utterance_id,
            revision: buffer.revision,
            segment: buffer.segment(text),
        })
    }
    async fn events(
        &self,
        mut audio: PcmReceiver,
        language: Option<SpeechLanguage>,
        events: &dyn StreamEventSink,
        context: &ExecutionContext,
        session_id: Uuid,
    ) -> Result<()> {
        context.run(self.recognizer.prepare(context)).await?;
        context
            .run(events.publish(SpeechStreamEvent::Started { session_id }))
            .await?;
        let mut buffer = UtteranceBuffer::default();
        let mut expected = 0;
        loop {
            let chunk = context.run(async { Ok(audio.recv().await) }).await?;
            let Some(chunk) = chunk else {
                break;
            };
            let chunk = chunk?;
            if chunk.sequence != expected {
                return Err(CoreError::new(
                    ErrorCode::InvalidAudio,
                    "Нарушена последовательность PCM-чанков",
                ));
            }
            if chunk.samples.is_empty() || !chunk.samples.len().is_multiple_of(SAMPLE_WIDTH) {
                return Err(CoreError::new(
                    ErrorCode::InvalidAudio,
                    "Нужны целые непустые PCM-сэмплы",
                ));
            }
            if chunk.samples.len() as f64
                > self.settings.max_chunk_seconds * PCM_BYTES_PER_SECOND as f64
            {
                return Err(CoreError::new(
                    ErrorCode::AudioLimitExceeded,
                    "Слишком большой PCM-чанк",
                ));
            }
            expected += 1;
            buffer.append(chunk, &self.settings);
            if buffer.final_due(&self.settings) {
                let event = self
                    .final_event(&mut buffer, session_id, language, context)
                    .await?;
                context.run(events.publish(event)).await?;
                buffer.next_utterance();
            } else if buffer.partial_due(&self.settings) && audio.is_empty() {
                let text = self.recognize(&buffer, language, context).await?;
                buffer.partial_bytes = buffer.samples.len();
                if buffer.previous_text.as_ref() != Some(&text) {
                    buffer.revision += 1;
                    buffer.previous_text = Some(text.clone());
                    context
                        .run(events.publish(SpeechStreamEvent::Partial {
                            session_id,
                            utterance_id: buffer.utterance_id,
                            revision: buffer.revision,
                            segment: buffer.segment(text),
                        }))
                        .await?;
                }
            }
        }
        if !buffer.samples.is_empty() {
            context
                .run(
                    events.publish(
                        self.final_event(&mut buffer, session_id, language, context)
                            .await?,
                    ),
                )
                .await?;
        }
        context.check()?;
        context
            .run(events.publish(SpeechStreamEvent::Ended {
                session_id,
                status: StreamStatus::Completed,
            }))
            .await
    }
}
#[async_trait]
impl StreamingRecognizer for WindowedStreamingRecognizer {
    async fn prepare(&self, context: &ExecutionContext) -> Result<()> {
        context.run(self.recognizer.prepare(context)).await
    }

    async fn recognize_stream(
        &self,
        audio: PcmReceiver,
        language: Option<SpeechLanguage>,
        events: Arc<dyn StreamEventSink>,
        context: &ExecutionContext,
    ) -> Result<()> {
        let session_id = Uuid::new_v4();
        let result = self
            .events(audio, language, events.as_ref(), context, session_id)
            .await;
        if let Err(error) = &result {
            let terminal = if error.code == ErrorCode::Cancelled {
                SpeechStreamEvent::Ended {
                    session_id,
                    status: StreamStatus::Cancelled,
                }
            } else {
                SpeechStreamEvent::Failed {
                    session_id,
                    code: if error.code == ErrorCode::DeadlineExceeded {
                        ErrorCode::EngineTimeout
                    } else {
                        error.code
                    },
                    message: error.message.clone(),
                }
            };
            // Потребитель может перестать читать stdout; уведомление не должно блокировать закрытие модели.
            match tokio::time::timeout(
                std::time::Duration::from_secs_f64(self.settings.engine.shutdown_timeout_seconds),
                events.publish(terminal),
            )
            .await
            {
                Ok(Err(delivery)) => {
                    tracing::error!(error=?delivery,"Не удалось доставить завершающее событие STT")
                }
                Ok(Ok(())) => {}
                Err(_) => tracing::warn!("Потребитель не принял завершающее событие STT"),
            }
            if error.code == ErrorCode::Cancelled {
                return Ok(());
            }
        }
        result
    }
}
