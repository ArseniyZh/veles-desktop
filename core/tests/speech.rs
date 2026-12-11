mod common;
use common::{Recognizer, SpeechEvents, voice};
use serde_json::json;
use std::{
    sync::{Arc, atomic::Ordering},
    time::Duration,
};
use tokio::{sync::mpsc, time::Instant};
use veles_core::{
    core::configuration::{RecordingSettings, Settings, StreamingSettings},
    error::ErrorCode,
    runtime::contracts::ExecutionContext,
    speech::{
        audio::{pcm_level, pcm_to_wav, wav_samples},
        contracts::{
            PcmChunk, RecordingRequest, RecordingTranscriber, SpeechLanguage, SpeechRecognizer,
            SpeechStreamEvent, StreamStatus, StreamingRecognizer, Timing, TranscriptSegment,
        },
        recording_workflow::{
            RecordingWorkflow,
            contracts::{
                AudioInfo, DiarizedTranscript, SpeakerDiarizer, SpeakerInterval, SpeakerTimeline,
            },
        },
        recordings::pause_boundary,
        streaming::WindowedStreamingRecognizer,
    },
};
fn recording_settings() -> RecordingSettings {
    let mut p = common::payload();
    p["stt"] = common::engine();
    p["stt"]["recording"] = json!({"chunk_seconds":1});
    Settings::from_value(p).unwrap().stt.unwrap()
}
fn streaming_settings() -> StreamingSettings {
    let mut p = common::payload();
    p["stt_streaming"] = common::engine();
    p["stt_streaming"]["partial_interval_seconds"] = json!(0.2);
    p["stt_streaming"]["silence_seconds"] = json!(0.4);
    p["stt_streaming"]["window_seconds"] = json!(2);
    Settings::from_value(p).unwrap().stt_streaming.unwrap()
}
fn write_wav(path: &std::path::Path, samples: &[u8]) {
    std::fs::write(path, pcm_to_wav(samples).unwrap().content).unwrap();
}
#[test]
fn pcm_round_trip_preserves_every_sample() {
    for duration in [0.01, 0.2, 1.0, 2.1] {
        let samples = voice(duration);
        let audio = pcm_to_wav(&samples).unwrap();
        let restored: Vec<u8> = wav_samples(&audio.content)
            .unwrap()
            .into_iter()
            .flat_map(i16::to_le_bytes)
            .collect();
        assert_eq!(samples, restored);
        assert!(!audio.silent);
    }
}
#[test]
fn only_exact_zero_pcm_is_silent() {
    assert!(pcm_to_wav(&[0; 100]).unwrap().silent);
    assert!(!pcm_to_wav(&[1, 0]).unwrap().silent);
}
#[test]
fn incomplete_pcm_is_rejected() {
    for bytes in [vec![], vec![0], vec![0, 0, 0]] {
        assert_eq!(
            pcm_to_wav(&bytes).unwrap_err().code,
            ErrorCode::InvalidAudio
        );
    }
}
#[test]
fn invalid_wav_is_rejected() {
    for bytes in [vec![], vec![1, 2, 3], b"RIFF incomplete".to_vec()] {
        assert_eq!(
            wav_samples(&bytes).unwrap_err().code,
            ErrorCode::InvalidAudio
        );
    }
}
#[test]
fn unsupported_layout_is_rejected() {
    for (channels, rate, bits) in [(2, 16000, 16), (1, 8000, 16), (1, 16000, 8), (1, 16000, 32)] {
        let mut bytes = std::io::Cursor::new(Vec::new());
        let mut output = hound::WavWriter::new(
            &mut bytes,
            hound::WavSpec {
                channels,
                sample_rate: rate,
                bits_per_sample: bits,
                sample_format: hound::SampleFormat::Int,
            },
        )
        .unwrap();
        for _ in 0..100 {
            output.write_sample(0i32).unwrap();
        }
        output.finalize().unwrap();
        assert_eq!(
            wav_samples(&bytes.into_inner()).unwrap_err().code,
            ErrorCode::UnsupportedAudio
        );
    }
}
#[test]
fn rms_is_normalized_and_empty_is_quiet() {
    assert_eq!(pcm_level(&[]), 0.);
    assert_eq!(pcm_level(&[0, 128]), 1.);
    assert!((pcm_level(&[0, 64]) - 0.5).abs() < 1e-8);
}
#[test]
fn pause_boundary_preserves_long_context() {
    let samples = [voice(1.), vec![0; 16000], voice(2.)].concat();
    assert_eq!(pause_boundary(&samples[..64000]), 48000);
}
#[test]
fn invalid_transcript_segment_is_rejected() {
    for (start, end) in [(-1., 1.), (2., 1.), (0., f64::NAN), (f64::INFINITY, 1.)] {
        assert!(
            TranscriptSegment {
                start_seconds: start,
                end_seconds: end,
                text: String::new(),
                timing: Timing::Chunk
            }
            .validate()
            .is_err()
        );
    }
}
#[tokio::test]
async fn recording_is_bounded_and_timestamps_are_global() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("recording.wav");
    let samples = voice(3.);
    write_wav(&path, &samples);
    let model = Recognizer::new();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model.clone(),
        settings: recording_settings(),
    };
    let result = transcriber
        .transcribe_recording(
            RecordingRequest {
                audio_path: path,
                language: Some(SpeechLanguage::Ru),
            },
            &ExecutionContext::default(),
        )
        .await
        .unwrap();
    assert_eq!(
        result
            .segments
            .iter()
            .map(|s| (s.start_seconds, s.end_seconds))
            .collect::<Vec<_>>(),
        vec![(0., 1.), (1., 2.), (2., 3.)]
    );
    let recovered: Vec<u8> = model
        .requests
        .lock()
        .unwrap()
        .iter()
        .flat_map(|r| {
            wav_samples(&r.audio.content)
                .unwrap()
                .into_iter()
                .flat_map(i16::to_le_bytes)
        })
        .collect();
    assert_eq!(recovered, samples);
}
#[tokio::test]
async fn recording_uses_pauses_and_keeps_absolute_time_after_silence() {
    for (samples, expected) in [
        (
            [voice(8.), vec![0; 16000], voice(3.5)].concat(),
            vec![(0., 8.5), (8.5, 12.)],
        ),
        ([vec![0; 320000], voice(2.)].concat(), vec![(10., 12.)]),
    ] {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("recording.wav");
        write_wav(&path, &samples);
        let mut settings = recording_settings();
        settings.recording.chunk_seconds = 10.;
        let transcriber = RecordingWorkflow {
            diarizer: Arc::new(SingleSpeaker),
            recognizer: Recognizer::new(),
            settings,
        };
        let result = transcriber
            .transcribe_recording(
                RecordingRequest {
                    audio_path: path,
                    language: Some(SpeechLanguage::Ru),
                },
                &ExecutionContext::default(),
            )
            .await
            .unwrap();
        assert_eq!(
            result
                .segments
                .iter()
                .map(|s| (s.start_seconds, s.end_seconds))
                .collect::<Vec<_>>(),
            expected,
        );
        assert!(result.segments.iter().all(|s| s.timing == Timing::Chunk));
    }
}
#[tokio::test]
async fn silence_never_reaches_model() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("silence.wav");
    write_wav(&path, &vec![0; 3200]);
    let model = Recognizer::new();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model.clone(),
        settings: recording_settings(),
    };
    let result = transcriber
        .transcribe_recording(
            RecordingRequest {
                audio_path: path,
                language: None,
            },
            &ExecutionContext::default(),
        )
        .await
        .unwrap();
    assert!(result.text.is_empty());
    assert_eq!(model.calls.load(Ordering::SeqCst), 0);
}
#[tokio::test]
async fn expired_deadline_rejects_silence_before_io() {
    let model = Recognizer::new();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model,
        settings: recording_settings(),
    };
    let ctx = ExecutionContext {
        deadline: Some(Instant::now() - Duration::from_secs(1)),
        ..Default::default()
    };
    assert_eq!(
        transcriber
            .transcribe_recording(
                RecordingRequest {
                    audio_path: "missing.wav".into(),
                    language: None
                },
                &ctx
            )
            .await
            .unwrap_err()
            .code,
        ErrorCode::DeadlineExceeded
    );
}
#[tokio::test]
async fn recording_limits_cover_the_whole_file() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("voice.wav");
    write_wav(&path, &voice(2.));
    for by_size in [true, false] {
        let mut settings = recording_settings();
        if by_size {
            settings.recording.max_bytes = 100;
        } else {
            settings.recording.max_duration_seconds = 0.1;
        }
        let transcriber = RecordingWorkflow {
            diarizer: Arc::new(SingleSpeaker),
            recognizer: Recognizer::new(),
            settings,
        };
        assert_eq!(
            transcriber
                .transcribe_recording(
                    RecordingRequest {
                        audio_path: path.clone(),
                        language: None
                    },
                    &ExecutionContext::default()
                )
                .await
                .unwrap_err()
                .code,
            ErrorCode::AudioLimitExceeded
        );
    }
}
#[tokio::test]
async fn missing_file_and_directory_never_reach_model() {
    let dir = tempfile::tempdir().unwrap();
    let model = Recognizer::new();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model.clone(),
        settings: recording_settings(),
    };
    for path in [dir.path().to_path_buf(), dir.path().join("missing.wav")] {
        assert_eq!(
            transcriber
                .transcribe_recording(
                    RecordingRequest {
                        audio_path: path,
                        language: None
                    },
                    &ExecutionContext::default()
                )
                .await
                .unwrap_err()
                .code,
            ErrorCode::InvalidAudio
        );
    }
    assert_eq!(model.calls.load(Ordering::SeqCst), 0);
}
async fn stream_chunks(
    chunks: Vec<veles_core::error::Result<PcmChunk>>,
    context: &ExecutionContext,
) -> (Arc<SpeechEvents>, veles_core::error::Result<()>) {
    let model: Arc<dyn SpeechRecognizer> = Recognizer::new();
    let streaming = WindowedStreamingRecognizer {
        recognizer: model,
        settings: streaming_settings(),
    };
    let (tx, rx) = mpsc::channel(128);
    for chunk in chunks {
        tx.send(chunk).await.unwrap();
    }
    drop(tx);
    let events = Arc::new(SpeechEvents::default());
    let result = streaming
        .recognize_stream(rx, Some(SpeechLanguage::Ru), events.clone(), context)
        .await;
    (events, result)
}
fn chunks(samples: Vec<Vec<u8>>) -> Vec<veles_core::error::Result<PcmChunk>> {
    samples
        .into_iter()
        .enumerate()
        .map(|(sequence, samples)| {
            Ok(PcmChunk {
                sequence: sequence as u64,
                samples,
            })
        })
        .collect()
}
#[tokio::test]
async fn partial_precedes_source_eof() {
    let streaming = Arc::new(WindowedStreamingRecognizer {
        recognizer: Recognizer::new(),
        settings: streaming_settings(),
    });
    let (tx, rx) = mpsc::channel(2);
    let events = Arc::new(SpeechEvents::default());
    let sink = events.clone();
    let task = tokio::spawn(async move {
        streaming
            .recognize_stream(rx, None, sink, &ExecutionContext::default())
            .await
    });
    tx.send(Ok(PcmChunk {
        sequence: 0,
        samples: voice(0.2),
    }))
    .await
    .unwrap();
    tokio::time::timeout(Duration::from_secs(2), async {
        loop {
            if events
                .0
                .lock()
                .unwrap()
                .iter()
                .any(|e| matches!(e, SpeechStreamEvent::Partial { .. }))
            {
                break;
            }
            tokio::task::yield_now().await;
        }
    })
    .await
    .unwrap();
    assert!(!task.is_finished());
    drop(tx);
    task.await.unwrap().unwrap();
}
#[tokio::test]
async fn pause_and_eof_confirm_distinct_utterances() {
    let (events, result) = stream_chunks(
        chunks(vec![voice(0.2), vec![0; 6400], vec![0; 6400], voice(0.2)]),
        &ExecutionContext::default(),
    )
    .await;
    result.unwrap();
    let events = events.0.lock().unwrap();
    let finals: Vec<_> = events
        .iter()
        .filter_map(|e| {
            if let SpeechStreamEvent::Final { utterance_id, .. } = e {
                Some(*utterance_id)
            } else {
                None
            }
        })
        .collect();
    assert_eq!(finals, vec![0, 1]);
    assert!(matches!(
        events.last(),
        Some(SpeechStreamEvent::Ended {
            status: StreamStatus::Completed,
            ..
        })
    ));
}
#[tokio::test]
async fn silence_produces_no_text_events() {
    let (events, result) =
        stream_chunks(chunks(vec![vec![0; 6400]; 5]), &ExecutionContext::default()).await;
    result.unwrap();
    assert!(events.0.lock().unwrap().iter().all(|e| !matches!(
        e,
        SpeechStreamEvent::Partial { .. } | SpeechStreamEvent::Final { .. }
    )));
}
#[tokio::test]
async fn continuous_speech_is_split_at_window() {
    let (events, result) =
        stream_chunks(chunks(vec![voice(0.2); 25]), &ExecutionContext::default()).await;
    result.unwrap();
    let events = events.0.lock().unwrap();
    let finals: Vec<_> = events
        .iter()
        .filter_map(|e| {
            if let SpeechStreamEvent::Final { segment, .. } = e {
                Some(segment)
            } else {
                None
            }
        })
        .collect();
    assert_eq!(finals.len(), 3);
    assert!(
        finals
            .iter()
            .all(|s| s.end_seconds - s.start_seconds <= 2.00001)
    );
}
#[tokio::test]
async fn invalid_chunks_fail_without_success_terminal() {
    for chunk in [
        PcmChunk {
            sequence: 1,
            samples: voice(0.2),
        },
        PcmChunk {
            sequence: 0,
            samples: vec![],
        },
        PcmChunk {
            sequence: 0,
            samples: vec![0],
        },
        PcmChunk {
            sequence: 0,
            samples: voice(0.3),
        },
    ] {
        let (events, result) = stream_chunks(vec![Ok(chunk)], &ExecutionContext::default()).await;
        assert!(result.is_err());
        assert!(matches!(
            events.0.lock().unwrap().last(),
            Some(SpeechStreamEvent::Failed { .. })
        ));
    }
}
#[tokio::test]
async fn source_error_is_preserved() {
    let (events, result) = stream_chunks(
        vec![Err(veles_core::error::CoreError::new(
            ErrorCode::InvalidAudio,
            "Ошибка источника",
        ))],
        &ExecutionContext::default(),
    )
    .await;
    assert_eq!(result.unwrap_err().message, "Ошибка источника");
    assert!(matches!(
        events.0.lock().unwrap().last(),
        Some(SpeechStreamEvent::Failed { .. })
    ));
}
#[tokio::test]
async fn cancel_idle_stream_releases_receiver() {
    let streaming = WindowedStreamingRecognizer {
        recognizer: Recognizer::new(),
        settings: streaming_settings(),
    };
    let (tx, rx) = mpsc::channel(1);
    let events = Arc::new(SpeechEvents::default());
    let context = ExecutionContext::default();
    let cancel = context.cancellation.clone();
    let sink = events.clone();
    let task =
        tokio::spawn(async move { streaming.recognize_stream(rx, None, sink, &context).await });
    tokio::task::yield_now().await;
    cancel.cancel();
    task.await.unwrap().unwrap();
    assert!(tx.is_closed());
    assert!(matches!(
        events.0.lock().unwrap().last(),
        Some(SpeechStreamEvent::Ended {
            status: StreamStatus::Cancelled,
            ..
        })
    ));
}
#[tokio::test]
async fn idle_deadline_releases_receiver() {
    let streaming = WindowedStreamingRecognizer {
        recognizer: Recognizer::new(),
        settings: streaming_settings(),
    };
    let (tx, rx) = mpsc::channel(1);
    let events = Arc::new(SpeechEvents::default());
    let context = ExecutionContext {
        deadline: Some(Instant::now() + Duration::from_millis(20)),
        ..Default::default()
    };
    assert!(
        streaming
            .recognize_stream(rx, None, events.clone(), &context)
            .await
            .is_err()
    );
    assert!(tx.is_closed());
    assert!(matches!(
        events.0.lock().unwrap().last(),
        Some(SpeechStreamEvent::Failed {
            code: ErrorCode::EngineTimeout,
            ..
        })
    ));
}
#[tokio::test]
async fn small_recording_preserves_validated_snapshot() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("snapshot.wav");
    let original = pcm_to_wav(&voice(0.1)).unwrap().content;
    std::fs::write(&path, &original).unwrap();
    let model = Recognizer::new();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model.clone(),
        settings: recording_settings(),
    };
    transcriber
        .transcribe_recording(
            RecordingRequest {
                audio_path: path,
                language: None,
            },
            &ExecutionContext::default(),
        )
        .await
        .unwrap();
    assert_eq!(model.requests.lock().unwrap()[0].audio.content, original);
}
#[tokio::test]
async fn truncated_later_window_is_rejected() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("truncated.wav");
    let mut original = pcm_to_wav(&voice(2.)).unwrap().content;
    original.truncate(original.len() - 100);
    std::fs::write(&path, &original).unwrap();
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: Recognizer::new(),
        settings: recording_settings(),
    };
    assert_eq!(
        transcriber
            .transcribe_recording(
                RecordingRequest {
                    audio_path: path,
                    language: None
                },
                &ExecutionContext::default()
            )
            .await
            .unwrap_err()
            .code,
        ErrorCode::InvalidAudio
    );
}
struct BlockingRecognizer {
    reference: veles_core::models::contracts::ModelReference,
}
#[async_trait::async_trait]
impl veles_core::models::contracts::ModelConnection for BlockingRecognizer {
    fn reference(&self) -> &veles_core::models::contracts::ModelReference {
        &self.reference
    }
    async fn close(&self) -> veles_core::error::Result<()> {
        Ok(())
    }
}
#[async_trait::async_trait]
impl SpeechRecognizer for BlockingRecognizer {
    async fn prepare(&self, _: &ExecutionContext) -> veles_core::error::Result<()> {
        Ok(())
    }
    async fn transcribe(
        &self,
        _: veles_core::speech::contracts::RecognitionRequest,
        _: &ExecutionContext,
    ) -> veles_core::error::Result<veles_core::speech::contracts::Transcript> {
        std::future::pending().await
    }
}
#[tokio::test]
async fn recording_deadline_interrupts_backend_ignoring_context() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("blocked.wav");
    write_wav(&path, &voice(0.1));
    let model = Arc::new(BlockingRecognizer {
        reference: veles_core::models::contracts::ModelReference::new("test", "test").unwrap(),
    });
    let transcriber = RecordingWorkflow {
        diarizer: Arc::new(SingleSpeaker),
        recognizer: model,
        settings: recording_settings(),
    };
    let ctx = ExecutionContext {
        deadline: Some(Instant::now() + Duration::from_millis(20)),
        ..Default::default()
    };
    let result = tokio::time::timeout(
        Duration::from_millis(300),
        transcriber.transcribe_recording(
            RecordingRequest {
                audio_path: path,
                language: None,
            },
            &ctx,
        ),
    )
    .await
    .expect("deadline должен прерывать backend");
    assert_eq!(result.unwrap_err().code, ErrorCode::DeadlineExceeded);
}
struct BlockedTerminal;
struct FailingTerminal;
#[async_trait::async_trait]
impl veles_core::speech::contracts::StreamEventSink for FailingTerminal {
    async fn publish(&self, event: SpeechStreamEvent) -> veles_core::error::Result<()> {
        if matches!(
            event,
            SpeechStreamEvent::Ended { .. } | SpeechStreamEvent::Failed { .. }
        ) {
            Err(veles_core::error::CoreError::new(
                ErrorCode::EngineFailed,
                "Ошибка доставки события",
            ))
        } else {
            Ok(())
        }
    }
}

#[tokio::test]
async fn invalid_audio_is_preserved_when_terminal_delivery_fails() {
    let recognizer = WindowedStreamingRecognizer {
        recognizer: Recognizer::new(),
        settings: streaming_settings(),
    };
    let (sender, receiver) = mpsc::channel(1);
    sender
        .send(Ok(PcmChunk {
            sequence: 1,
            samples: voice(0.1),
        }))
        .await
        .unwrap();
    drop(sender);
    let error = recognizer
        .recognize_stream(
            receiver,
            None,
            Arc::new(FailingTerminal),
            &ExecutionContext::default(),
        )
        .await
        .unwrap_err();
    assert_eq!(error.code, ErrorCode::InvalidAudio);
}

#[async_trait::async_trait]
impl veles_core::speech::contracts::StreamEventSink for BlockedTerminal {
    async fn publish(&self, event: SpeechStreamEvent) -> veles_core::error::Result<()> {
        if matches!(
            event,
            SpeechStreamEvent::Ended { .. } | SpeechStreamEvent::Failed { .. }
        ) {
            std::future::pending().await
        } else {
            Ok(())
        }
    }
}
#[tokio::test]
async fn cancelled_stream_does_not_wait_forever_for_terminal_event() {
    let mut settings = streaming_settings();
    settings.engine.shutdown_timeout_seconds = 0.02;
    let recognizer = WindowedStreamingRecognizer {
        recognizer: Recognizer::new(),
        settings,
    };
    let (_sender, receiver) = mpsc::channel(1);
    let context = ExecutionContext::default();
    context.cancellation.cancel();
    tokio::time::timeout(
        Duration::from_millis(300),
        recognizer.recognize_stream(receiver, None, Arc::new(BlockedTerminal), &context),
    )
    .await
    .expect("blocked consumer prevented shutdown")
    .unwrap();
}
struct RevisingRecognizer(Arc<Recognizer>);
#[async_trait::async_trait]
impl veles_core::models::contracts::ModelConnection for RevisingRecognizer {
    fn reference(&self) -> &veles_core::models::contracts::ModelReference {
        veles_core::models::contracts::ModelConnection::reference(self.0.as_ref())
    }
    async fn close(&self) -> veles_core::error::Result<()> {
        Ok(())
    }
}
#[async_trait::async_trait]
impl SpeechRecognizer for RevisingRecognizer {
    async fn prepare(&self, context: &ExecutionContext) -> veles_core::error::Result<()> {
        context.check()
    }
    async fn transcribe(
        &self,
        request: veles_core::speech::contracts::RecognitionRequest,
        context: &ExecutionContext,
    ) -> veles_core::error::Result<veles_core::speech::contracts::Transcript> {
        let mut transcript = self.0.transcribe(request, context).await?;
        transcript.text = format!("revision {}", self.0.calls.load(Ordering::SeqCst));
        Ok(transcript)
    }
}
struct EventChannel(mpsc::Sender<SpeechStreamEvent>);
#[async_trait::async_trait]
impl veles_core::speech::contracts::StreamEventSink for EventChannel {
    async fn publish(&self, event: SpeechStreamEvent) -> veles_core::error::Result<()> {
        self.0.send(event).await.unwrap();
        Ok(())
    }
}
#[tokio::test]
async fn partial_revisions_replace_same_utterance_and_final_confirms_it() {
    let recognizer = WindowedStreamingRecognizer {
        recognizer: Arc::new(RevisingRecognizer(Recognizer::new())),
        settings: streaming_settings(),
    };
    let (audio, receiver) = mpsc::channel(1);
    let (events, mut output) = mpsc::channel(8);
    let task = tokio::spawn(async move {
        recognizer
            .recognize_stream(
                receiver,
                None,
                Arc::new(EventChannel(events)),
                &ExecutionContext::default(),
            )
            .await
    });
    assert!(matches!(
        output.recv().await,
        Some(SpeechStreamEvent::Started { .. })
    ));
    for sequence in 0..2 {
        audio
            .send(Ok(PcmChunk {
                sequence,
                samples: voice(0.2),
            }))
            .await
            .unwrap();
        let event = tokio::time::timeout(Duration::from_secs(2), output.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(
            matches!(event,SpeechStreamEvent::Partial{utterance_id:0,revision,..} if revision==sequence+1)
        );
    }
    drop(audio);
    assert!(matches!(
        output.recv().await,
        Some(SpeechStreamEvent::Final {
            utterance_id: 0,
            revision: 3,
            ..
        })
    ));
    assert!(matches!(
        output.recv().await,
        Some(SpeechStreamEvent::Ended {
            status: StreamStatus::Completed,
            ..
        })
    ));
    task.await.unwrap().unwrap();
}
struct RecordingFailure(ErrorCode);
#[async_trait::async_trait]
impl RecordingTranscriber for RecordingFailure {
    async fn transcribe_recording(
        &self,
        _: RecordingRequest,
        _: &ExecutionContext,
    ) -> veles_core::error::Result<DiarizedTranscript> {
        Err(veles_core::error::CoreError::new(self.0, "test error"))
    }
}
#[tokio::test]
async fn transcription_agent_only_normalizes_expected_speech_failures() {
    use veles_core::{
        agents::{registry::AgentRegistry, transcribe::transcription_definition},
        runtime::{
            contracts::{AgentInvocation, RunResult},
            service::AgentRuntime,
        },
    };
    for (failure, expected) in [
        (ErrorCode::InvalidAudio, ErrorCode::InvalidInput),
        (ErrorCode::EngineTimeout, ErrorCode::AgentFailed),
        (ErrorCode::Configuration, ErrorCode::Configuration),
    ] {
        let agent = transcription_definition(Arc::new(RecordingFailure(failure))).unwrap();
        let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![agent]).unwrap()));
        let result = runtime
            .execute(
                AgentInvocation {
                    agent_id: "transcribe".into(),
                    payload: json!({"audio_path":"/test.wav"}),
                },
                ExecutionContext::default(),
            )
            .await;
        if failure == ErrorCode::Configuration {
            assert_eq!(result.unwrap_err().code, expected);
        } else {
            assert!(matches!(result.unwrap(),RunResult::Failed{error,..} if error.code==expected));
        }
    }
}

struct SingleSpeaker;
#[async_trait::async_trait]
impl SpeakerDiarizer for SingleSpeaker {
    async fn diarize(
        &self,
        audio: AudioInfo,
        _: &ExecutionContext,
    ) -> veles_core::error::Result<SpeakerTimeline> {
        Ok(SpeakerTimeline {
            intervals: vec![SpeakerInterval {
                start_seconds: 0.,
                end_seconds: audio.duration_seconds,
                speaker_id: 0,
            }],
        })
    }
    async fn close(&self) -> veles_core::error::Result<()> {
        Ok(())
    }
}
