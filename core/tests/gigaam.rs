mod common;
use veles_core::{
    core::configuration::EngineSettings,
    error::ErrorCode,
    models::contracts::ModelConnection,
    runtime::contracts::ExecutionContext,
    speech::{
        adapters::gigaam::connection::GigaAmConnection,
        audio::pcm_to_wav,
        contracts::{RecognitionRequest, SpeechLanguage, SpeechRecognizer},
    },
};
#[tokio::test]
async fn missing_model_directory_keeps_the_filesystem_cause() {
    let root = tempfile::tempdir().unwrap();
    let mut settings: EngineSettings = serde_json::from_value(common::engine()).unwrap();
    settings.model_path = Some(root.path().join("missing"));
    let connection = GigaAmConnection::new(settings).unwrap();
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
async fn missing_weights_unsupported_language_and_closed_connection_are_explicit() {
    let settings: EngineSettings = serde_json::from_value(common::engine()).unwrap();
    let connection = GigaAmConnection::new(settings).unwrap();
    let context = ExecutionContext::default();
    let request = RecognitionRequest {
        audio: pcm_to_wav(&common::voice(0.1)).unwrap(),
        language: Some(SpeechLanguage::En),
    };
    assert_eq!(
        connection
            .transcribe(request, &context)
            .await
            .unwrap_err()
            .code,
        ErrorCode::UnsupportedLanguage
    );
    assert_eq!(
        connection.prepare(&context).await.unwrap_err().code,
        ErrorCode::ModelUnavailable
    );
    connection.close().await.unwrap();
    connection.close().await.unwrap();
    assert_eq!(
        connection.prepare(&context).await.unwrap_err().code,
        ErrorCode::EngineFailed
    );
}
