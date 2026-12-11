use crate::error::{CoreError, ErrorCode, Result};
use serde::Deserialize;
use std::path::{Component, Path};

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ArtifactFile {
    pub name: String,
    pub bytes: u64,
    pub sha256: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ArtifactManifest {
    pub id: String,
    pub revision: String,
    pub base_url: String,
    pub source_url: String,
    pub files: Vec<ArtifactFile>,
}

impl ArtifactManifest {
    pub fn parse(json: &str) -> Result<Self> {
        let manifest: Self = serde_json::from_str(json).map_err(|error| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Некорректный манифест модели",
                error,
            )
        })?;
        manifest.validate()?;
        Ok(manifest)
    }

    pub fn validate(&self) -> Result<()> {
        let identifier = |value: &str| {
            !value.is_empty()
                && value
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
        };
        let mut names = std::collections::HashSet::new();
        if !identifier(&self.id) || !identifier(&self.revision) || self.files.is_empty() {
            return Err(invalid_manifest());
        }
        let source = reqwest::Url::parse(&self.source_url).map_err(|error| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Недопустимый источник модели",
                error,
            )
        })?;
        if source.scheme() != "https"
            || source.host_str().is_none()
            || !source.username().is_empty()
            || source.password().is_some()
        {
            return Err(invalid_manifest());
        }
        for file in &self.files {
            let mut components = Path::new(&file.name).components();
            if !matches!(components.next(), Some(Component::Normal(_)))
                || components.next().is_some()
                || file.name.contains(['/', '\\'])
                || file.name.starts_with('.')
                || !file
                    .name
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.'))
                || file.bytes == 0
                || file.sha256.len() != 64
                || !file.sha256.bytes().all(|byte| byte.is_ascii_hexdigit())
                || !names.insert(&file.name)
            {
                return Err(invalid_manifest());
            }
        }
        Ok(())
    }
}

fn invalid_manifest() -> CoreError {
    CoreError::new(
        ErrorCode::Configuration,
        "Недопустимый контракт файлов модели",
    )
}
