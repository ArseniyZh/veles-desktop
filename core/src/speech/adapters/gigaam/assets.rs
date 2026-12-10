use crate::{
    artifacts::{cache::ArtifactCache, manifest::ArtifactManifest},
    core::paths::model_cache_directory,
    error::Result,
};
use std::path::PathBuf;
use tokio_util::sync::CancellationToken;

pub fn manifest() -> Result<ArtifactManifest> {
    ArtifactManifest::parse(include_str!(
        "../../../../packaging/models/gigaam-v3-e2e-rnnt.json"
    ))
}

pub async fn prepare_model(cancellation: &CancellationToken) -> Result<PathBuf> {
    let manifest = manifest()?;
    let root = model_cache_directory()?;
    ArtifactCache::new(&root, &manifest)?
        .prepare(cancellation)
        .await
}
