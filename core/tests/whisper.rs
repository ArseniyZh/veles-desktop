mod common;
use common::{engine_events, wait_for_request, whisper_settings};
use std::{sync::Arc, time::Duration};
use veles_core::{
    error::ErrorCode,
    models::contracts::ModelConnection,
    runtime::contracts::ExecutionContext,
    speech::{
        adapters::whisper_cpp::connection::WhisperCppConnection,
        audio::pcm_to_wav,
        contracts::{RecognitionRequest, SpeechLanguage, SpeechRecognizer, Timing},
    },
};
fn request(language: Option<SpeechLanguage>) -> RecognitionRequest {
    RecognitionRequest {
        audio: pcm_to_wav(&common::voice(0.1)).unwrap(),
        language,
    }
}
#[cfg(unix)]
fn assert_stopped(path: &std::path::Path) {
    for line in engine_events(path) {
        if let Some(pid) = line.strip_prefix("start:") {
            let pid = pid.parse::<i32>().unwrap();
            let result = unsafe { libc::kill(pid, 0) };
            assert_eq!(result, -1, "process {pid} survived");
        }
    }
}
#[cfg(not(unix))]
fn assert_stopped(_path: &std::path::Path) {}
#[tokio::test]
async fn lazy_process_is_reused_and_closed() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "normal").unwrap();
    let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
    assert!(engine_events(&path).is_empty());
    for language in [Some(SpeechLanguage::Ru), Some(SpeechLanguage::En), None] {
        assert_eq!(
            connection
                .transcribe(request(language), &ExecutionContext::default())
                .await
                .unwrap()
                .text,
            "Распознанный текст"
        );
    }
    connection.close().await.unwrap();
    let events = engine_events(&path);
    assert_eq!(events.iter().filter(|e| e.starts_with("start:")).count(), 1);
    assert_eq!(
        events
            .iter()
            .filter(|e| e.starts_with("request:"))
            .cloned()
            .collect::<Vec<_>>(),
        vec!["request:ru", "request:en", "request:auto"]
    );
    assert_stopped(&path);
}
#[tokio::test]
async fn failures_release_actual_process() {
    for mode in [
        "bad-json",
        "bad-schema",
        "bad-segments",
        "http-error",
        "huge",
        "crash",
    ] {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("mode");
        std::fs::write(&path, mode).unwrap();
        let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
        assert_eq!(
            connection
                .transcribe(request(None), &ExecutionContext::default())
                .await
                .unwrap_err()
                .code,
            ErrorCode::EngineFailed,
            "{mode}"
        );
        connection.close().await.unwrap();
        assert_stopped(&path);
    }
}
#[tokio::test]
async fn timeouts_stop_actual_process() {
    for mode in ["block", "loading"] {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("mode");
        std::fs::write(&path, mode).unwrap();
        let mut settings = whisper_settings(&path);
        settings.startup_timeout_seconds = 0.15;
        settings.request_timeout_seconds = 0.15;
        let connection = WhisperCppConnection::new(settings).unwrap();
        let error = tokio::time::timeout(
            Duration::from_secs(3),
            connection.transcribe(request(None), &ExecutionContext::default()),
        )
        .await
        .unwrap()
        .unwrap_err();
        assert_eq!(error.code, ErrorCode::EngineTimeout);
        connection.close().await.unwrap();
        assert_stopped(&path);
    }
}
#[tokio::test]
async fn cancellation_stops_inference_and_allows_restart() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "block").unwrap();
    let connection = Arc::new(WhisperCppConnection::new(whisper_settings(&path)).unwrap());
    let context = ExecutionContext::default();
    let cancellation = context.cancellation.clone();
    let shared = connection.clone();
    let task = tokio::spawn(async move { shared.transcribe(request(None), &context).await });
    wait_for_request(&path).await;
    cancellation.cancel();
    assert_eq!(task.await.unwrap().unwrap_err().code, ErrorCode::Cancelled);
    assert_stopped(&path);
    std::fs::write(&path, "normal").unwrap();
    assert!(
        connection
            .transcribe(request(None), &ExecutionContext::default())
            .await
            .is_ok()
    );
    connection.close().await.unwrap();
    assert_stopped(&path);
}
#[tokio::test]
async fn cancelling_waiting_request_does_not_stop_active_one() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "block").unwrap();
    let connection = Arc::new(WhisperCppConnection::new(whisper_settings(&path)).unwrap());
    let first = ExecutionContext::default();
    let cancel = first.cancellation.clone();
    let shared = connection.clone();
    let task = tokio::spawn(async move { shared.transcribe(request(None), &first).await });
    wait_for_request(&path).await;
    let second = ExecutionContext::default();
    second.cancellation.cancel();
    assert_eq!(
        connection
            .transcribe(request(None), &second)
            .await
            .unwrap_err()
            .code,
        ErrorCode::Cancelled
    );
    assert!(!task.is_finished());
    cancel.cancel();
    task.await.unwrap().unwrap_err();
    connection.close().await.unwrap();
    assert_stopped(&path);
}
#[tokio::test]
async fn closed_connection_cannot_restart() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "normal").unwrap();
    let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
    connection.close().await.unwrap();
    assert!(
        connection
            .prepare(&ExecutionContext::default())
            .await
            .is_err()
    );
    assert!(engine_events(&path).is_empty());
}
#[tokio::test]
async fn missing_weights_fail_without_spawning() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("missing");
    let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
    assert_eq!(
        connection
            .transcribe(request(None), &ExecutionContext::default())
            .await
            .unwrap_err()
            .code,
        ErrorCode::ModelUnavailable
    );
    connection.close().await.unwrap();
    assert!(engine_events(&path).is_empty());
}

#[tokio::test]
async fn missing_model_file_keeps_the_filesystem_cause() {
    let directory = tempfile::tempdir().unwrap();
    let connection =
        WhisperCppConnection::new(whisper_settings(&directory.path().join("missing"))).unwrap();
    let error = connection
        .prepare(&ExecutionContext::default())
        .await
        .unwrap_err();
    assert_eq!(error.code, ErrorCode::ModelUnavailable);
    assert!(
        std::error::Error::source(&error)
            .unwrap()
            .is::<std::io::Error>()
    );
    connection.close().await.unwrap();
}
#[tokio::test]
async fn model_timestamps_are_preserved() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "timestamps").unwrap();
    let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
    let transcript = connection
        .transcribe(request(None), &ExecutionContext::default())
        .await
        .unwrap();
    assert_eq!(transcript.segments.len(), 1);
    assert_eq!(transcript.segments[0].timing, Timing::Model);
    assert_eq!(transcript.segments[0].end_seconds, 0.1);
    connection.close().await.unwrap();
    assert_stopped(&path);
}
#[tokio::test]
async fn shutdown_kills_engine_ignoring_termination() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "ignore-term").unwrap();
    let mut settings = whisper_settings(&path);
    settings.request_timeout_seconds = 0.1;
    let connection = WhisperCppConnection::new(settings).unwrap();
    assert!(
        connection
            .transcribe(request(None), &ExecutionContext::default())
            .await
            .is_err()
    );
    connection.close().await.unwrap();
    assert_stopped(&path);
}
#[tokio::test]
async fn crashed_engine_can_restart() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "crash").unwrap();
    let connection = WhisperCppConnection::new(whisper_settings(&path)).unwrap();
    assert!(
        connection
            .transcribe(request(None), &ExecutionContext::default())
            .await
            .is_err()
    );
    std::fs::write(&path, "normal").unwrap();
    assert!(
        connection
            .transcribe(request(None), &ExecutionContext::default())
            .await
            .is_ok()
    );
    connection.close().await.unwrap();
    assert_stopped(&path);
}
#[tokio::test]
async fn aborted_request_kills_owned_process() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("mode");
    std::fs::write(&path, "block").unwrap();
    let connection = Arc::new(WhisperCppConnection::new(whisper_settings(&path)).unwrap());
    let shared = connection.clone();
    let task = tokio::spawn(async move {
        shared
            .transcribe(request(None), &ExecutionContext::default())
            .await
    });
    wait_for_request(&path).await;
    task.abort();
    assert!(task.await.unwrap_err().is_cancelled());
    connection.close().await.unwrap();
    tokio::time::sleep(Duration::from_millis(30)).await;
    assert_stopped(&path);
}
