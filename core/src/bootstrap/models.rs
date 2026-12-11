use crate::{
    artifacts::{
        cache::ArtifactCache,
        manifest::ArtifactManifest,
        progress::{ArtifactProgress, PreparationPhase},
    },
    error::Result,
    speech::adapters::{diarization, gigaam},
};
use async_trait::async_trait;
use serde::Serialize;
use std::path::PathBuf;
use tokio_util::sync::CancellationToken;

#[derive(Clone, Debug, Serialize)]
pub struct ModelDownload {
    pub id: String,
    pub bytes: u64,
    pub source_url: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct ModelPreparation {
    pub phase: PreparationPhase,
    pub completed_bytes: u64,
    pub total_bytes: u64,
    pub model: Option<String>,
    pub models: Vec<ModelDownload>,
}

#[async_trait]
pub trait ModelProgress: Send + Sync {
    async fn publish(&self, state: ModelPreparation) -> Result<()>;
}

/// Обязательный комплект приложения определяется теми же манифестами, что и адаптеры.
pub struct ModelSet {
    root: PathBuf,
    manifests: Vec<ArtifactManifest>,
}
impl ModelSet {
    pub fn standard(root: PathBuf) -> Result<Self> {
        let mut manifests = vec![gigaam::assets::manifest()?];
        manifests.extend(diarization::assets::manifests()?);
        Ok(Self::new(root, manifests))
    }
    pub fn new(root: PathBuf, manifests: Vec<ArtifactManifest>) -> Self {
        Self { root, manifests }
    }
    fn snapshot(&self, phase: PreparationPhase, completed_bytes: u64) -> ModelPreparation {
        ModelPreparation {
            phase,
            completed_bytes,
            total_bytes: self
                .manifests
                .iter()
                .flat_map(|m| &m.files)
                .map(|f| f.bytes)
                .sum(),
            model: None,
            models: self
                .manifests
                .iter()
                .map(|manifest| ModelDownload {
                    id: manifest.id.clone(),
                    bytes: manifest.files.iter().map(|file| file.bytes).sum(),
                    source_url: manifest.source_url.clone(),
                })
                .collect(),
        }
    }
    pub async fn check(
        &self,
        cancellation: &CancellationToken,
        progress: &dyn ModelProgress,
    ) -> Result<ModelPreparation> {
        progress
            .publish(self.snapshot(PreparationPhase::Checking, 0))
            .await?;
        let mut completed = 0;
        for manifest in &self.manifests {
            completed += ArtifactCache::new(&self.root, manifest)?
                .inspect(cancellation)
                .await?;
        }
        let mut state = self.snapshot(PreparationPhase::Required, completed);
        if completed == state.total_bytes {
            state.phase = PreparationPhase::Ready;
        }
        progress.publish(state.clone()).await?;
        Ok(state)
    }
    pub async fn prepare(
        &self,
        cancellation: &CancellationToken,
        progress: &dyn ModelProgress,
    ) -> Result<ModelPreparation> {
        let mut completed = 0;
        let catalog = self.snapshot(PreparationPhase::Checking, 0);
        for manifest in &self.manifests {
            let observer = ModelArtifactProgress {
                progress,
                model: &manifest.id,
                offset: completed,
                total: catalog.total_bytes,
                models: catalog.models.clone(),
            };
            ArtifactCache::new(&self.root, manifest)?
                .prepare_with_progress(cancellation, &observer)
                .await?;
            completed += manifest.files.iter().map(|f| f.bytes).sum::<u64>();
        }
        let state = self.snapshot(PreparationPhase::Ready, completed);
        progress.publish(state.clone()).await?;
        Ok(state)
    }
}
struct ModelArtifactProgress<'a> {
    progress: &'a dyn ModelProgress,
    model: &'a str,
    offset: u64,
    total: u64,
    models: Vec<ModelDownload>,
}
#[async_trait]
impl ArtifactProgress for ModelArtifactProgress<'_> {
    async fn report(&self, phase: PreparationPhase, bytes: u64) -> Result<()> {
        self.progress
            .publish(ModelPreparation {
                phase,
                completed_bytes: self.offset + bytes,
                total_bytes: self.total,
                model: Some(self.model.into()),
                models: self.models.clone(),
            })
            .await
    }
}
