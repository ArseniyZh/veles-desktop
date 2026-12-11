use crate::{
    artifacts::{cache::ArtifactCache, manifest::ArtifactManifest},
    core::paths::model_cache_directory,
    error::Result,
};
use std::path::PathBuf;
use tokio_util::sync::CancellationToken;

pub struct DiarizationModels {
    pub segmentation: PathBuf,
    pub embedding: PathBuf,
}
pub async fn prepare_models(cancellation: &CancellationToken) -> Result<DiarizationModels> {
    let root = model_cache_directory()?;
    let [segmentation, embedding] = manifests()?;
    Ok(DiarizationModels {
        segmentation: ArtifactCache::new(&root, &segmentation)?
            .prepare(cancellation)
            .await?
            .join("model.onnx"),
        embedding: ArtifactCache::new(&root, &embedding)?
            .prepare(cancellation)
            .await?
            .join("nemo_en_titanet_small.onnx"),
    })
}
pub fn manifests() -> Result<[ArtifactManifest; 2]> {
    let segmentation = ArtifactManifest::parse(include_str!(
        "../../../../packaging/models/pyannote-segmentation-3-0.json"
    ))?;
    let embedding = ArtifactManifest::parse(include_str!(
        "../../../../packaging/models/titanet-small.json"
    ))?;
    Ok([segmentation, embedding])
}
