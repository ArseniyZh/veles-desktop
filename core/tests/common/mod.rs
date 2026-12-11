#![allow(
    dead_code,
    reason = "Общие fixtures используются разными интеграционными тестами"
)]
use async_trait::async_trait;
use serde_json::{Value, json};
use std::sync::{
    Arc, Mutex,
    atomic::{AtomicUsize, Ordering},
};
use veles_core::{
    core::configuration::Settings,
    error::{CoreError, ErrorCode, Result},
    models::contracts::{ModelConnection, ModelReference},
    runtime::contracts::{EventSink, RunEvent},
    speech::contracts::{
        RecognitionRequest, SpeechRecognizer, SpeechStreamEvent, StreamEventSink, Transcript,
    },
};
pub const TOKEN: &str = "test-token-with-at-least-32-characters";
pub fn payload() -> Value {
    json!({"schema_version":1,"api":{"host":"127.0.0.1","port":8765,"auth_token":TOKEN,"shutdown_timeout_seconds":10},"logging":{"level":"INFO"}})
}
pub fn settings() -> Settings {
    Settings::from_value(payload()).unwrap()
}
pub fn engine() -> Value {
    json!({"provider":"gigaam","model_path":std::env::temp_dir().join("gigaam"),"model_id":"gigaam-v3-e2e-rnnt"})
}
#[derive(Default)]
pub struct Events(pub Mutex<Vec<RunEvent>>);
#[async_trait]
impl EventSink for Events {
    fn publish_on_drop(&self, event: RunEvent) {
        self.0.lock().unwrap().push(event);
    }
    async fn publish(&self, event: RunEvent) -> Result<()> {
        self.0.lock().unwrap().push(event);
        Ok(())
    }
}
#[derive(Default)]
pub struct SpeechEvents(pub Mutex<Vec<SpeechStreamEvent>>);
#[async_trait]
impl StreamEventSink for SpeechEvents {
    async fn publish(&self, event: SpeechStreamEvent) -> Result<()> {
        self.0.lock().unwrap().push(event);
        Ok(())
    }
}
pub struct Recognizer {
    reference: ModelReference,
    pub calls: AtomicUsize,
    pub requests: Mutex<Vec<RecognitionRequest>>,
    pub closed: AtomicUsize,
    pub failure: Option<ErrorCode>,
    pub close_failure: Option<ErrorCode>,
    pub text: String,
}
impl Recognizer {
    pub fn new() -> Arc<Self> {
        Arc::new(Self {
            reference: ModelReference::new("test", "test").unwrap(),
            calls: AtomicUsize::new(0),
            requests: Mutex::new(vec![]),
            closed: AtomicUsize::new(0),
            failure: None,
            close_failure: None,
            text: "Распознанный текст".into(),
        })
    }
}
#[async_trait]
impl ModelConnection for Recognizer {
    fn reference(&self) -> &ModelReference {
        &self.reference
    }
    async fn close(&self) -> Result<()> {
        self.closed.fetch_add(1, Ordering::SeqCst);
        if let Some(code) = self.close_failure {
            return Err(CoreError::new(code, "Ошибка закрытия тестового движка"));
        }
        Ok(())
    }
}
#[async_trait]
impl SpeechRecognizer for Recognizer {
    async fn prepare(&self, ctx: &veles_core::runtime::contracts::ExecutionContext) -> Result<()> {
        ctx.check()
    }
    async fn transcribe(
        &self,
        request: RecognitionRequest,
        ctx: &veles_core::runtime::contracts::ExecutionContext,
    ) -> Result<Transcript> {
        ctx.check()?;
        self.calls.fetch_add(1, Ordering::SeqCst);
        self.requests.lock().unwrap().push(request);
        if let Some(code) = self.failure {
            return Err(CoreError::new(code, "Ошибка тестового движка"));
        }
        Ok(Transcript {
            text: self.text.clone(),
            segments: vec![],
        })
    }
}
pub fn voice(seconds: f64) -> Vec<u8> {
    (0..(seconds * 16000.) as usize)
        .flat_map(|i| {
            if i % 2 == 0 {
                1000i16.to_le_bytes()
            } else {
                (-1000i16).to_le_bytes()
            }
        })
        .collect()
}

pub fn fake_engine() -> std::path::PathBuf {
    static EXECUTABLE: std::sync::OnceLock<std::path::PathBuf> = std::sync::OnceLock::new();
    EXECUTABLE
        .get_or_init(|| {
            let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
            let directory = std::env::var_os("CARGO_TARGET_DIR")
                .map(std::path::PathBuf::from)
                .unwrap_or_else(|| root.join("target"))
                .join("test-fixtures");
            std::fs::create_dir_all(&directory).unwrap();
            let path = directory.join(if cfg!(windows) {
                "engine.exe"
            } else {
                "engine"
            });
            let compiler = std::env::var_os("RUSTC")
                .map(std::path::PathBuf::from)
                .unwrap_or_else(|| std::path::PathBuf::from("rustc"));
            let result = std::process::Command::new(compiler)
                .arg("--edition=2024")
                .arg("-O")
                .arg(root.join("tests/fixtures/engine.rs"))
                .arg("-o")
                .arg(&path)
                .output()
                .unwrap();
            assert!(
                result.status.success(),
                "{}",
                String::from_utf8_lossy(&result.stderr)
            );
            path
        })
        .clone()
}
pub fn whisper_settings(path: &std::path::Path) -> veles_core::core::configuration::EngineSettings {
    let mut p = payload();
    p["stt"] = json!({"provider":"whisper.cpp","executable":fake_engine(),"model_path":path,"model_id":"test","startup_timeout_seconds":2,"request_timeout_seconds":2,"shutdown_timeout_seconds":0.1});
    Settings::from_value(p).unwrap().stt.unwrap().engine
}
pub fn engine_events(path: &std::path::Path) -> Vec<String> {
    std::fs::read_to_string(path.with_extension("events"))
        .unwrap_or_default()
        .lines()
        .map(str::to_owned)
        .collect()
}
pub async fn wait_for_request(path: &std::path::Path) {
    tokio::time::timeout(std::time::Duration::from_secs(3), async {
        loop {
            if engine_events(path)
                .iter()
                .any(|e| e.starts_with("request:"))
            {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
    })
    .await
    .unwrap();
}

pub fn fake_diarization_library() -> std::path::PathBuf {
    static LIBRARY: std::sync::OnceLock<std::path::PathBuf> = std::sync::OnceLock::new();
    LIBRARY
        .get_or_init(|| {
            let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
            let directory = root.join("target/test-fixtures");
            std::fs::create_dir_all(&directory).unwrap();
            let path = directory.join(format!(
                "{}diarization{}",
                std::env::consts::DLL_PREFIX,
                std::env::consts::DLL_SUFFIX
            ));
            let compiler = std::env::var_os("RUSTC").unwrap_or_else(|| "rustc".into());
            let output = std::process::Command::new(compiler)
                .args(["--edition=2024", "--crate-type=cdylib", "-O"])
                .arg(root.join("tests/fixtures/diarization.rs"))
                .arg("-o")
                .arg(&path)
                .output()
                .unwrap();
            assert!(
                output.status.success(),
                "{}",
                String::from_utf8_lossy(&output.stderr)
            );
            path
        })
        .clone()
}
