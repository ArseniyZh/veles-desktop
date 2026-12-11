use super::manifest::{ArtifactFile, ArtifactManifest};
use super::progress::{ArtifactProgress, NoProgress, PreparationPhase};
use crate::error::{CoreError, ErrorCode, Result};
use fs2::FileExt;
use sha2::{Digest, Sha256};
use std::{
    fs::File,
    io::ErrorKind,
    path::{Path, PathBuf},
    time::Duration,
};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio_util::sync::CancellationToken;

const VERIFY_BUFFER_BYTES: usize = 64 * 1024;
const LOCK_POLL_INTERVAL: Duration = Duration::from_millis(100);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(20);
const READ_TIMEOUT: Duration = Duration::from_secs(60);
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(1800);
const PROGRESS_REPORT_INTERVAL: Duration = Duration::from_millis(100);
const PART_PREFIX: &str = ".download-";

pub struct ArtifactCache<'a> {
    directory: PathBuf,
    manifest: &'a ArtifactManifest,
    base_url: reqwest::Url,
    client: reqwest::Client,
}

impl<'a> ArtifactCache<'a> {
    pub fn new(root: &Path, manifest: &'a ArtifactManifest) -> Result<Self> {
        manifest.validate()?;
        let base_url = reqwest::Url::parse(&manifest.base_url).map_err(cache_error)?;
        if !matches!(base_url.scheme(), "https" | "http")
            || !base_url.username().is_empty()
            || base_url.password().is_some()
            || base_url.query().is_some()
            || base_url.fragment().is_some()
            || !base_url.path().ends_with('/')
        {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Недопустимый адрес файлов модели",
            ));
        }
        let client = reqwest::Client::builder()
            .connect_timeout(CONNECT_TIMEOUT)
            .read_timeout(READ_TIMEOUT)
            .timeout(DOWNLOAD_TIMEOUT)
            .build()
            .map_err(|error| cache_error(error.without_url()))?;
        Ok(Self {
            directory: root.join(&manifest.id).join(&manifest.revision),
            manifest,
            base_url,
            client,
        })
    }

    pub fn directory(&self) -> &Path {
        &self.directory
    }

    pub async fn prepare(&self, cancellation: &CancellationToken) -> Result<PathBuf> {
        self.prepare_with_progress(cancellation, &NoProgress).await
    }

    pub async fn prepare_with_progress(
        &self,
        cancellation: &CancellationToken,
        progress: &dyn ArtifactProgress,
    ) -> Result<PathBuf> {
        tokio::select! { biased;
            _ = cancellation.cancelled() => Err(CoreError::new(ErrorCode::Cancelled, "Подготовка модели отменена")),
            result = self.install(progress) => result,
        }
    }

    /// Проверка не создаёт каталогов и не обращается к сети.
    pub async fn inspect(&self, cancellation: &CancellationToken) -> Result<u64> {
        let inspection = async {
            let mut completed = 0;
            for file in &self.manifest.files {
                if self.valid_cached_file(file).await? {
                    completed += file.bytes;
                }
            }
            Ok(completed)
        };
        tokio::select! { biased;
            _ = cancellation.cancelled() => Err(CoreError::new(ErrorCode::Cancelled, "Проверка моделей отменена")),
            result = inspection => result,
        }
    }

    async fn install(&self, progress: &dyn ArtifactProgress) -> Result<PathBuf> {
        tokio::fs::create_dir_all(&self.directory)
            .await
            .map_err(cache_error)?;
        let _lease = self.acquire_lock().await?;
        self.remove_abandoned_downloads().await?;
        let mut completed = 0;
        for file in &self.manifest.files {
            progress
                .report(PreparationPhase::Checking, completed)
                .await?;
            if !self.valid_cached_file(file).await? {
                tracing::info!(model=%self.manifest.id, artifact=%file.name, "Загрузка файла модели");
                self.download(file, completed, progress).await?;
            }
            completed += file.bytes;
            progress
                .report(PreparationPhase::Checking, completed)
                .await?;
        }
        Ok(self.directory.clone())
    }

    async fn acquire_lock(&self) -> Result<File> {
        loop {
            let path = self.directory.join(".download.lock");
            let locked = tokio::task::spawn_blocking(move || {
                let file = std::fs::OpenOptions::new()
                    .read(true)
                    .write(true)
                    .create(true)
                    .truncate(false)
                    .open(path)?;
                match file.try_lock_exclusive() {
                    Ok(()) => Ok(Some(file)),
                    Err(error) if error.kind() == ErrorKind::WouldBlock => Ok(None),
                    Err(error) => Err(error),
                }
            })
            .await
            .map_err(cache_error)?
            .map_err(cache_error)?;
            if let Some(file) = locked {
                return Ok(file);
            }
            tokio::time::sleep(LOCK_POLL_INTERVAL).await;
        }
    }

    async fn remove_abandoned_downloads(&self) -> Result<()> {
        let mut entries = tokio::fs::read_dir(&self.directory)
            .await
            .map_err(cache_error)?;
        while let Some(entry) = entries.next_entry().await.map_err(cache_error)? {
            if entry.file_name().to_string_lossy().starts_with(PART_PREFIX)
                && !entry.file_type().await.map_err(cache_error)?.is_dir()
            {
                tokio::fs::remove_file(entry.path())
                    .await
                    .map_err(cache_error)?;
            }
        }
        Ok(())
    }

    async fn valid_cached_file(&self, expected: &ArtifactFile) -> Result<bool> {
        let path = self.directory.join(&expected.name);
        let metadata = match tokio::fs::symlink_metadata(&path).await {
            Ok(metadata) => metadata,
            Err(error) if error.kind() == ErrorKind::NotFound => return Ok(false),
            Err(error) => return Err(cache_error(error)),
        };
        if !metadata.is_file() || metadata.len() != expected.bytes {
            return Ok(false);
        }
        let mut file = tokio::fs::File::open(path).await.map_err(cache_error)?;
        let mut buffer = vec![0; VERIFY_BUFFER_BYTES];
        let mut digest = Sha256::new();
        loop {
            let count = file.read(&mut buffer).await.map_err(cache_error)?;
            if count == 0 {
                break;
            }
            digest.update(&buffer[..count]);
        }
        Ok(format!("{:x}", digest.finalize()).eq_ignore_ascii_case(&expected.sha256))
    }

    async fn download(
        &self,
        expected: &ArtifactFile,
        offset: u64,
        progress: &dyn ArtifactProgress,
    ) -> Result<()> {
        progress
            .report(PreparationPhase::Downloading, offset)
            .await?;
        let url = self.base_url.join(&expected.name).map_err(cache_error)?;
        let mut response = self
            .client
            .get(url)
            .send()
            .await
            .and_then(reqwest::Response::error_for_status)
            .map_err(|error| cache_error(error.without_url()))?;
        if response
            .content_length()
            .is_some_and(|bytes| bytes != expected.bytes)
        {
            return Err(invalid_download(&expected.name));
        }
        let directory = self.directory.clone();
        let temporary = tokio::task::spawn_blocking(move || {
            tempfile::Builder::new()
                .prefix(PART_PREFIX)
                .suffix(".part")
                .tempfile_in(directory)
        })
        .await
        .map_err(cache_error)?
        .map_err(cache_error)?;
        let (file, path) = temporary.into_parts();
        let mut file = tokio::fs::File::from_std(file);
        let mut digest = Sha256::new();
        let mut received = 0u64;
        let mut last_report = tokio::time::Instant::now();
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|error| cache_error(error.without_url()))?
        {
            received = received
                .checked_add(chunk.len() as u64)
                .ok_or_else(|| invalid_download(&expected.name))?;
            if received > expected.bytes {
                return Err(invalid_download(&expected.name));
            }
            file.write_all(&chunk).await.map_err(cache_error)?;
            digest.update(&chunk);
            if last_report.elapsed() >= PROGRESS_REPORT_INTERVAL {
                progress
                    .report(PreparationPhase::Downloading, offset + received)
                    .await?;
                last_report = tokio::time::Instant::now();
            }
        }
        progress
            .report(PreparationPhase::Verifying, offset + received)
            .await?;
        if received != expected.bytes
            || !format!("{:x}", digest.finalize()).eq_ignore_ascii_case(&expected.sha256)
        {
            return Err(invalid_download(&expected.name));
        }
        file.sync_all().await.map_err(cache_error)?;
        drop(file);
        let destination = self.directory.join(&expected.name);
        // TempPath сохраняет RAII-очистку при ошибке; persist заменяет файл атомарно.
        tokio::task::spawn_blocking(move || path.persist(destination))
            .await
            .map_err(cache_error)?
            .map_err(cache_error)?;
        Ok(())
    }
}

fn invalid_download(name: &str) -> CoreError {
    CoreError::caused_by(
        ErrorCode::ModelUnavailable,
        format!("Размер или SHA-256 файла модели не совпадает: {name}"),
        super::failure::InvalidArtifact,
    )
}

fn cache_error(error: impl std::error::Error + Send + Sync + 'static) -> CoreError {
    CoreError::caused_by(
        ErrorCode::ModelUnavailable,
        "Не удалось подготовить файлы модели",
        error,
    )
}
