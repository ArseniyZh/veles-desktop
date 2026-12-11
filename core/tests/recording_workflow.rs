mod common;
use async_trait::async_trait;
use std::sync::Arc;
use veles_core::{
    core::configuration::Settings,
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::{ExecutionContext, RunEvent, StageStatus},
    speech::{
        audio::pcm_to_wav,
        contracts::{RecordingRequest, RecordingTranscriber},
        recording_workflow::{
            RecordingWorkflow,
            contracts::{
                AudioInfo, SpeakerDiarizer, SpeakerInterval, SpeakerTimeline, SpeechAttribution,
            },
        },
    },
};
struct Timeline(Vec<(f64, f64, u32)>);
#[async_trait]
impl SpeakerDiarizer for Timeline {
    async fn diarize(&self, _: AudioInfo, _: &ExecutionContext) -> Result<SpeakerTimeline> {
        Ok(SpeakerTimeline {
            intervals: self
                .0
                .iter()
                .map(
                    |&(start_seconds, end_seconds, speaker_id)| SpeakerInterval {
                        start_seconds,
                        end_seconds,
                        speaker_id,
                    },
                )
                .collect(),
        })
    }
    async fn close(&self) -> Result<()> {
        Ok(())
    }
}
fn workflow(diarizer: Arc<dyn SpeakerDiarizer>) -> RecordingWorkflow {
    let mut payload = common::payload();
    payload["stt"] = common::engine();
    payload["stt"]["recording"] = serde_json::json!({"chunk_seconds":10});
    RecordingWorkflow {
        recognizer: common::Recognizer::new(),
        diarizer,
        settings: Settings::from_value(payload).unwrap().stt.unwrap(),
    }
}
async fn process(
    workflow: RecordingWorkflow,
    context: &ExecutionContext,
) -> Result<veles_core::speech::recording_workflow::contracts::DiarizedTranscript> {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("recording.wav");
    std::fs::write(&path, pcm_to_wav(&common::voice(30.)).unwrap().content).unwrap();
    workflow
        .transcribe_recording(
            RecordingRequest {
                audio_path: path,
                language: None,
            },
            context,
        )
        .await
}
#[tokio::test]
async fn numbers_speakers_by_first_appearance_and_preserves_returning_speaker() {
    let result = process(
        workflow(Arc::new(Timeline(vec![
            (2., 5., 42),
            (8., 10., 7),
            (12., 15., 42),
        ]))),
        &ExecutionContext::default(),
    )
    .await
    .unwrap();
    let turns: Vec<_> = result
        .segments
        .iter()
        .map(|s| (s.start_seconds, s.end_seconds, s.attribution))
        .collect();
    assert_eq!(
        turns,
        vec![
            (2., 5., SpeechAttribution::Speaker { speaker_id: 1 }),
            (8., 10., SpeechAttribution::Speaker { speaker_id: 2 }),
            (12., 15., SpeechAttribution::Speaker { speaker_id: 1 })
        ]
    );
}
#[tokio::test]
async fn resolves_overlaps_and_splits_long_turn_without_dropping_short_reply() {
    let result = process(
        workflow(Arc::new(Timeline(vec![
            (0., 12., 42),
            (11., 12.2, 7),
            (15., 29., 42),
        ]))),
        &ExecutionContext::default(),
    )
    .await
    .unwrap();
    let turns: Vec<_> = result
        .segments
        .iter()
        .map(|s| (s.start_seconds, s.end_seconds, s.attribution))
        .collect();
    assert_eq!(
        turns,
        vec![
            (0., 10., SpeechAttribution::Speaker { speaker_id: 1 }),
            (10., 11., SpeechAttribution::Speaker { speaker_id: 1 }),
            (11., 12., SpeechAttribution::Overlap),
            (12., 12.2, SpeechAttribution::Speaker { speaker_id: 2 }),
            (15., 25., SpeechAttribution::Speaker { speaker_id: 1 }),
            (25., 29., SpeechAttribution::Speaker { speaker_id: 1 }),
        ]
    );
}

#[tokio::test]
async fn nested_overlap_resumes_original_speaker_and_never_introduces_a_phantom_id() {
    let result = process(
        workflow(Arc::new(Timeline(vec![(1., 9., 42), (3., 4., 7)]))),
        &ExecutionContext::default(),
    )
    .await
    .unwrap();
    let turns: Vec<_> = result
        .segments
        .iter()
        .map(|s| (s.start_seconds, s.end_seconds, s.attribution))
        .collect();
    assert_eq!(
        turns,
        vec![
            (1., 3., SpeechAttribution::Speaker { speaker_id: 1 }),
            (3., 4., SpeechAttribution::Overlap),
            (4., 9., SpeechAttribution::Speaker { speaker_id: 1 })
        ]
    );
}
#[tokio::test]
async fn touching_turns_and_duplicate_cluster_intervals_are_not_overlap() {
    let result = process(
        workflow(Arc::new(Timeline(vec![
            (1., 5., 42),
            (3., 8., 42),
            (8., 9., 7),
        ]))),
        &ExecutionContext::default(),
    )
    .await
    .unwrap();
    let turns: Vec<_> = result
        .segments
        .iter()
        .map(|s| (s.start_seconds, s.end_seconds, s.attribution))
        .collect();
    assert_eq!(
        turns,
        vec![
            (1., 8., SpeechAttribution::Speaker { speaker_id: 1 }),
            (8., 9., SpeechAttribution::Speaker { speaker_id: 2 })
        ]
    );
}
#[tokio::test]
async fn changing_participants_inside_overlap_remain_one_unattributed_block() {
    let result = process(
        workflow(Arc::new(Timeline(vec![
            (0., 5., 42),
            (1., 4., 7),
            (2., 3., 9),
        ]))),
        &ExecutionContext::default(),
    )
    .await
    .unwrap();
    let turns: Vec<_> = result
        .segments
        .iter()
        .map(|s| (s.start_seconds, s.end_seconds, s.attribution))
        .collect();
    assert_eq!(
        turns,
        vec![
            (0., 1., SpeechAttribution::Speaker { speaker_id: 1 }),
            (1., 4., SpeechAttribution::Overlap),
            (4., 5., SpeechAttribution::Speaker { speaker_id: 1 })
        ]
    );
}
#[tokio::test]
async fn overlap_marker_is_preserved_when_stt_cannot_recognize_the_mixture() {
    let mut recognizer = common::Recognizer::new();
    Arc::get_mut(&mut recognizer).unwrap().text.clear();
    let mut pipeline = workflow(Arc::new(Timeline(vec![(0., 5., 42), (0., 5., 7)])));
    pipeline.recognizer = recognizer;
    let result = process(pipeline, &ExecutionContext::default())
        .await
        .unwrap();
    assert_eq!(result.segments.len(), 1);
    assert_eq!(result.segments[0].attribution, SpeechAttribution::Overlap);
    assert!(result.segments[0].text.is_empty());
}

#[tokio::test]
async fn empty_timeline_skips_recognition_and_emits_all_node_boundaries() {
    let events = Arc::new(common::Events::default());
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    let mut pipeline = workflow(Arc::new(Timeline(vec![])));
    let recognizer = common::Recognizer::new();
    pipeline.recognizer = recognizer.clone();
    let result = process(pipeline, &context).await.unwrap();
    assert!(result.segments.is_empty());
    assert_eq!(
        recognizer.calls.load(std::sync::atomic::Ordering::SeqCst),
        0
    );
    let stages: Vec<_> = events
        .0
        .lock()
        .unwrap()
        .iter()
        .filter_map(|e| {
            if let RunEvent::Stage { node, status, .. } = e {
                Some((node.clone(), *status))
            } else {
                None
            }
        })
        .collect();
    assert_eq!(stages.len(), 8);
    assert_eq!(stages[0], ("inspect_audio".into(), StageStatus::Started));
    assert_eq!(
        stages[7],
        ("transcribe_utterances".into(), StageStatus::Completed)
    );
}
#[tokio::test]
async fn invalid_speaker_interval_stops_before_recognition() {
    let mut pipeline = workflow(Arc::new(Timeline(vec![(f64::NAN, 1., 0)])));
    let recognizer = common::Recognizer::new();
    pipeline.recognizer = recognizer.clone();
    assert_eq!(
        process(pipeline, &ExecutionContext::default())
            .await
            .unwrap_err()
            .code,
        ErrorCode::EngineFailed
    );
    assert_eq!(
        recognizer.calls.load(std::sync::atomic::Ordering::SeqCst),
        0
    );
}
struct Failure;
#[async_trait]
impl SpeakerDiarizer for Failure {
    async fn diarize(&self, _: AudioInfo, _: &ExecutionContext) -> Result<SpeakerTimeline> {
        Err(CoreError::new(ErrorCode::ModelUnavailable, "test"))
    }
    async fn close(&self) -> Result<()> {
        Ok(())
    }
}
#[tokio::test]
async fn failed_node_publishes_failure_and_stops_following_nodes() {
    let events = Arc::new(common::Events::default());
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    assert_eq!(
        process(workflow(Arc::new(Failure)), &context)
            .await
            .unwrap_err()
            .code,
        ErrorCode::ModelUnavailable
    );
    assert!(
        matches!(events.0.lock().unwrap().last(),Some(RunEvent::Stage {node,status:StageStatus::Failed,..}) if node=="diarize_speakers")
    );
}
#[tokio::test]
async fn stage_events_are_published_as_a_separate_atomic_json_snapshot() {
    use veles_core::{cli::progress::ProgressFile, runtime::contracts::EventSink};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("progress.json");
    let events = ProgressFile { path: path.clone() };
    let run_id = uuid::Uuid::new_v4();
    for status in [StageStatus::Started, StageStatus::Completed] {
        events
            .publish(RunEvent::Stage {
                run_id,
                node: "diarize_speakers".into(),
                status,
            })
            .await
            .unwrap();
    }
    let saved: RunEvent = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
    assert!(matches!(
        saved,
        RunEvent::Stage {
            status: StageStatus::Completed,
            ..
        }
    ));
    assert!(!dir.path().join("progress.tmp").exists());
}
struct BlockedDiarizer;
#[async_trait]
impl SpeakerDiarizer for BlockedDiarizer {
    async fn diarize(&self, _: AudioInfo, _: &ExecutionContext) -> Result<SpeakerTimeline> {
        std::future::pending().await
    }
    async fn close(&self) -> Result<()> {
        Ok(())
    }
}
#[tokio::test]
async fn dropping_a_running_node_publishes_cancellation() {
    let events = Arc::new(common::Events::default());
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    let task =
        tokio::spawn(async move { process(workflow(Arc::new(BlockedDiarizer)), &context).await });
    tokio::time::timeout(std::time::Duration::from_secs(2),async{
        loop{
            if events.0.lock().unwrap().iter().any(|e|matches!(e,RunEvent::Stage{node,status:StageStatus::Started,..} if node=="diarize_speakers")){break;}
            tokio::task::yield_now().await;
        }
    }).await.unwrap();
    task.abort();
    assert!(task.await.unwrap_err().is_cancelled());
    assert!(
        matches!(events.0.lock().unwrap().last(),Some(RunEvent::Stage{node,status:StageStatus::Cancelled,..}) if node=="diarize_speakers")
    );
}
