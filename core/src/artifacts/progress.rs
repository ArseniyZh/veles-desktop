use crate::error::Result;
use async_trait::async_trait;
use serde::Serialize;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PreparationPhase {
    Checking,
    Required,
    Downloading,
    Verifying,
    Ready,
}

#[async_trait]
pub trait ArtifactProgress: Send + Sync {
    async fn report(&self, phase: PreparationPhase, completed_bytes: u64) -> Result<()>;
}

pub struct NoProgress;
#[async_trait]
impl ArtifactProgress for NoProgress {
    async fn report(&self, _: PreparationPhase, _: u64) -> Result<()> {
        Ok(())
    }
}
