use serde::{Deserialize, Serialize};
use std::error::Error;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    Configuration,
    InvalidAudio,
    UnsupportedAudio,
    UnsupportedLanguage,
    AudioLimitExceeded,
    ModelUnavailable,
    EngineFailed,
    EngineTimeout,
    Cancelled,
    DeadlineExceeded,
    AgentNotFound,
    InvalidInput,
    AgentFailed,
}

#[derive(Debug, thiserror::Error)]
#[error("{message}")]
pub struct CoreError {
    pub code: ErrorCode,
    pub message: String,
    #[source]
    source: Option<Box<dyn Error + Send + Sync>>,
}

impl CoreError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            source: None,
        }
    }

    pub fn caused_by(
        code: ErrorCode,
        message: impl Into<String>,
        source: impl Error + Send + Sync + 'static,
    ) -> Self {
        Self {
            code,
            message: message.into(),
            source: Some(Box::new(source)),
        }
    }
}

pub type Result<T> = std::result::Result<T, CoreError>;
