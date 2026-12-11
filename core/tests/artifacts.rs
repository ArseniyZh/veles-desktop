use axum::{
    Router,
    body::Body,
    http::{Response, StatusCode},
    routing::get,
};
use fs2::FileExt;
use sha2::{Digest, Sha256};
use std::{
    path::Path,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};
use tokio_util::sync::CancellationToken;
use veles_core::{
    artifacts::{
        cache::ArtifactCache,
        manifest::{ArtifactFile, ArtifactManifest},
    },
    error::ErrorCode,
};

const CONTENT: &[u8] = b"verified model bytes";

#[derive(Clone)]
enum Reply {
    Data(Vec<u8>),
    Chunked(Vec<u8>),
    Missing,
    Interrupted,
}

struct Origin {
    url: String,
    hits: Arc<AtomicUsize>,
    server: tokio::task::JoinHandle<()>,
}
impl Origin {
    async fn new(reply: Reply) -> Self {
        let hits = Arc::new(AtomicUsize::new(0));
        let count = hits.clone();
        let app = Router::new().route(
            "/model.bin",
            get(move || {
                let reply = reply.clone();
                let count = count.clone();
                async move {
                    count.fetch_add(1, Ordering::SeqCst);
                    match reply {
                        Reply::Data(content) => Response::new(Body::from(content)),
                        Reply::Chunked(content) => {
                            Response::new(Body::from_stream(futures_util::stream::once(async {
                                Ok::<_, std::io::Error>(content)
                            })))
                        }
                        Reply::Missing => Response::builder()
                            .status(StatusCode::NOT_FOUND)
                            .body(Body::empty())
                            .unwrap(),
                        Reply::Interrupted => {
                            let initial = futures_util::stream::once(async {
                                Ok::<_, std::io::Error>(vec![1u8])
                            });
                            let stalled =
                                futures_util::stream::pending::<std::io::Result<Vec<u8>>>();
                            Response::new(Body::from_stream(futures_util::StreamExt::chain(
                                initial, stalled,
                            )))
                        }
                    }
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let server = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        Self { url, hits, server }
    }
}
impl Drop for Origin {
    fn drop(&mut self) {
        self.server.abort();
    }
}
fn manifest(origin: &Origin) -> ArtifactManifest {
    ArtifactManifest {
        id: "test-model".into(),
        revision: "revision1".into(),
        base_url: origin.url.clone(),
        source_url: "https://example.invalid/test-model".into(),
        files: vec![ArtifactFile {
            name: "model.bin".into(),
            bytes: CONTENT.len() as u64,
            sha256: format!("{:x}", Sha256::digest(CONTENT)),
        }],
    }
}
fn has_partial_file(directory: &Path) -> bool {
    std::fs::read_dir(directory).unwrap().any(|entry| {
        entry
            .unwrap()
            .file_name()
            .to_string_lossy()
            .starts_with(".download-")
    })
}

#[tokio::test]
async fn downloads_once_and_uses_verified_cache_without_network() {
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    let path = cache.prepare(&CancellationToken::new()).await.unwrap();
    assert_eq!(std::fs::read(path.join("model.bin")).unwrap(), CONTENT);
    assert_eq!(origin.hits.load(Ordering::SeqCst), 1);
    drop(origin);
    assert_eq!(
        cache.prepare(&CancellationToken::new()).await.unwrap(),
        path
    );
}

#[tokio::test]
async fn repairs_corruption_and_removes_abandoned_partial_files() {
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    std::fs::create_dir_all(cache.directory()).unwrap();
    std::fs::write(cache.directory().join("model.bin"), vec![0; CONTENT.len()]).unwrap();
    std::fs::write(
        cache.directory().join(".download-abandoned.part"),
        b"partial",
    )
    .unwrap();
    let path = cache.prepare(&CancellationToken::new()).await.unwrap();
    assert_eq!(std::fs::read(path.join("model.bin")).unwrap(), CONTENT);
    assert!(!has_partial_file(&path));
}

#[tokio::test]
async fn bad_download_does_not_replace_an_existing_file() {
    let origin = Origin::new(Reply::Data(vec![0; CONTENT.len()])).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    std::fs::create_dir_all(cache.directory()).unwrap();
    let original = b"previous version";
    std::fs::write(cache.directory().join("model.bin"), original).unwrap();
    let error = cache.prepare(&CancellationToken::new()).await.unwrap_err();
    assert_eq!(error.code, ErrorCode::ModelUnavailable);
    assert_eq!(
        std::fs::read(cache.directory().join("model.bin")).unwrap(),
        original
    );
    assert!(!has_partial_file(cache.directory()));
}

#[tokio::test]
async fn oversized_download_is_rejected_without_publishing() {
    let origin = Origin::new(Reply::Chunked(vec![0; CONTENT.len() + 1])).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    assert_eq!(
        cache
            .prepare(&CancellationToken::new())
            .await
            .unwrap_err()
            .code,
        ErrorCode::ModelUnavailable
    );
    assert!(!cache.directory().join("model.bin").exists());
}

#[tokio::test]
async fn http_error_preserves_failure_without_leaking_url() {
    let origin = Origin::new(Reply::Missing).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    let error = cache.prepare(&CancellationToken::new()).await.unwrap_err();
    assert_eq!(error.code, ErrorCode::ModelUnavailable);
    assert!(!format!("{error:?}").contains(&origin.url));
    assert!(!cache.directory().join("model.bin").exists());
}

#[tokio::test]
async fn cancellation_removes_partial_download_and_releases_lock() {
    let origin = Origin::new(Reply::Interrupted).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    let cancellation = CancellationToken::new();
    let operation = cache.prepare(&cancellation);
    tokio::pin!(operation);
    let cancel_after_partial = async {
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                if cache.directory().exists() && has_partial_file(cache.directory()) {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();
        cancellation.cancel();
    };
    let (result, ()) = tokio::join!(&mut operation, cancel_after_partial);
    assert_eq!(result.unwrap_err().code, ErrorCode::Cancelled);
    assert!(!has_partial_file(cache.directory()));
    let lock = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open(cache.directory().join(".download.lock"))
        .unwrap();
    lock.try_lock_exclusive().unwrap();
}

#[tokio::test]
async fn concurrent_installations_share_one_download() {
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let first = ArtifactCache::new(directory.path(), &spec).unwrap();
    let second = ArtifactCache::new(directory.path(), &spec).unwrap();
    let cancellation = CancellationToken::new();
    let (first, second) = tokio::join!(first.prepare(&cancellation), second.prepare(&cancellation));
    assert_eq!(first.unwrap(), second.unwrap());
    assert_eq!(origin.hits.load(Ordering::SeqCst), 1);
}

#[test]
fn manifests_reject_paths_reserved_files_and_invalid_hashes() {
    for name in [
        "../escape",
        "/absolute",
        "nested/file",
        "nested\\file",
        ".download.lock",
    ] {
        let spec = ArtifactManifest {
            id: "model".into(),
            revision: "rev".into(),
            base_url: "https://example.invalid/".into(),
            source_url: "https://example.invalid/test-model".into(),
            files: vec![ArtifactFile {
                name: name.into(),
                bytes: 1,
                sha256: "0".repeat(64),
            }],
        };
        assert!(spec.validate().is_err(), "{name}");
    }
    assert!(ArtifactManifest::parse(r#"{"id":"model","revision":"rev","base_url":"https://example.invalid/","files":[],"unknown":true}"#).is_err());
}

#[test]
fn managed_model_catalog_is_pinned_and_cache_is_outside_checkout() {
    let spec = veles_core::speech::adapters::gigaam::assets::manifest().unwrap();
    assert_eq!(spec.files.len(), 6);
    assert!(spec.base_url.contains(&spec.revision));
    let home = tempfile::tempdir().unwrap();
    let cache = veles_core::core::paths::default_model_cache(home.path());
    assert!(cache.starts_with(home.path()));
    assert_eq!(cache.file_name().unwrap(), "models");
}

#[tokio::test]
async fn truncated_stream_is_rejected_without_publishing() {
    let origin = Origin::new(Reply::Chunked(CONTENT[..3].to_vec())).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    assert_eq!(
        cache
            .prepare(&CancellationToken::new())
            .await
            .unwrap_err()
            .code,
        ErrorCode::ModelUnavailable
    );
    assert!(!cache.directory().join("model.bin").exists());
    assert!(!has_partial_file(cache.directory()));
}

#[tokio::test]
async fn cancellation_does_not_wait_for_another_process_lock() {
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let spec = manifest(&origin);
    let directory = tempfile::tempdir().unwrap();
    let cache = ArtifactCache::new(directory.path(), &spec).unwrap();
    std::fs::create_dir_all(cache.directory()).unwrap();
    let lock = std::fs::File::create(cache.directory().join(".download.lock")).unwrap();
    lock.lock_exclusive().unwrap();
    let cancellation = CancellationToken::new();
    let cancel = async {
        tokio::time::sleep(Duration::from_millis(150)).await;
        cancellation.cancel();
    };
    let (result, ()) = tokio::time::timeout(Duration::from_secs(2), async {
        tokio::join!(cache.prepare(&cancellation), cancel)
    })
    .await
    .unwrap();
    assert_eq!(result.unwrap_err().code, ErrorCode::Cancelled);
    assert_eq!(origin.hits.load(Ordering::SeqCst), 0);
}

#[tokio::test]
async fn invalid_hashes_and_duplicate_names_are_rejected() {
    let origin = Origin::new(Reply::Missing).await;
    for hash in ["0".repeat(63), "z".repeat(64)] {
        let mut spec = manifest(&origin);
        spec.files[0].sha256 = hash;
        assert!(spec.validate().is_err());
    }
    let mut spec = manifest(&origin);
    spec.files.push(manifest(&origin).files.remove(0));
    assert!(spec.validate().is_err());
}

#[derive(Default)]
struct PreparationEvents(tokio::sync::Mutex<Vec<veles_core::bootstrap::models::ModelPreparation>>);
#[async_trait::async_trait]
impl veles_core::bootstrap::models::ModelProgress for PreparationEvents {
    async fn publish(
        &self,
        state: veles_core::bootstrap::models::ModelPreparation,
    ) -> veles_core::error::Result<()> {
        self.0.lock().await.push(state);
        Ok(())
    }
}

#[tokio::test]
async fn inspection_is_read_only_and_detects_corruption_and_new_revision() {
    use veles_core::{artifacts::progress::PreparationPhase, bootstrap::models::ModelSet};
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let directory = tempfile::tempdir().unwrap();
    let root = directory.path().join("absent");
    let events = PreparationEvents::default();
    let cancel = CancellationToken::new();
    let models = ModelSet::new(root.clone(), vec![manifest(&origin)]);
    let missing = models.check(&cancel, &events).await.unwrap();
    assert_eq!(missing.phase, PreparationPhase::Required);
    assert_eq!(missing.completed_bytes, 0);
    assert!(!root.exists());
    assert_eq!(origin.hits.load(Ordering::SeqCst), 0);
    models.prepare(&cancel, &events).await.unwrap();
    let spec = manifest(&origin);
    let file = root.join(&spec.id).join(&spec.revision).join("model.bin");
    std::fs::write(&file, vec![0; CONTENT.len()]).unwrap();
    assert_eq!(
        models.check(&cancel, &events).await.unwrap().phase,
        PreparationPhase::Required
    );
    assert_eq!(origin.hits.load(Ordering::SeqCst), 1);
    models.prepare(&cancel, &events).await.unwrap();
    drop(origin);
    assert_eq!(
        models.check(&cancel, &events).await.unwrap().phase,
        PreparationPhase::Ready
    );
    let mut next = spec;
    next.revision = "revision2".into();
    assert_eq!(
        ModelSet::new(root, vec![next])
            .check(&cancel, &events)
            .await
            .unwrap()
            .phase,
        PreparationPhase::Required
    );
}

#[tokio::test]
async fn preparation_progress_accounts_for_cached_files_and_finishes_after_verification() {
    use veles_core::{artifacts::progress::PreparationPhase, bootstrap::models::ModelSet};
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let directory = tempfile::tempdir().unwrap();
    let first = manifest(&origin);
    ArtifactCache::new(directory.path(), &first)
        .unwrap()
        .prepare(&CancellationToken::new())
        .await
        .unwrap();
    let mut second = manifest(&origin);
    second.id = "another-model".into();
    let models = ModelSet::new(directory.path().into(), vec![first, second]);
    let events = PreparationEvents::default();
    let result = models
        .prepare(&CancellationToken::new(), &events)
        .await
        .unwrap();
    assert_eq!(result.total_bytes, CONTENT.len() as u64 * 2);
    let states = events.0.lock().await;
    assert!(
        states
            .windows(2)
            .all(|pair| pair[0].completed_bytes <= pair[1].completed_bytes)
    );
    let verifying = states
        .iter()
        .position(|state| state.phase == PreparationPhase::Verifying)
        .unwrap();
    assert!(
        states[..verifying]
            .iter()
            .all(|state| state.phase != PreparationPhase::Ready)
    );
    assert_eq!(states.last().unwrap().phase, PreparationPhase::Ready);
    assert_eq!(states.last().unwrap().completed_bytes, result.total_bytes);
    assert_eq!(origin.hits.load(Ordering::SeqCst), 2);
}

#[tokio::test]
async fn failed_preparation_never_reports_ready_and_can_be_retried() {
    use veles_core::{artifacts::progress::PreparationPhase, bootstrap::models::ModelSet};
    let bad_origin = Origin::new(Reply::Missing).await;
    let directory = tempfile::tempdir().unwrap();
    let events = PreparationEvents::default();
    let cancel = CancellationToken::new();
    let models = ModelSet::new(directory.path().into(), vec![manifest(&bad_origin)]);
    assert!(models.prepare(&cancel, &events).await.is_err());
    assert!(
        events
            .0
            .lock()
            .await
            .iter()
            .all(|state| state.phase != PreparationPhase::Ready)
    );
    let origin = Origin::new(Reply::Data(CONTENT.to_vec())).await;
    let models = ModelSet::new(directory.path().into(), vec![manifest(&origin)]);
    assert_eq!(
        models.prepare(&cancel, &events).await.unwrap().phase,
        PreparationPhase::Ready
    );
}

#[tokio::test]
async fn preparation_errors_distinguish_http_network_and_integrity() {
    use veles_core::artifacts::failure::PreparationFailure;
    let missing = Origin::new(Reply::Missing).await;
    let spec = manifest(&missing);
    let directory = tempfile::tempdir().unwrap();
    let failure = ArtifactCache::new(directory.path(), &spec)
        .unwrap()
        .prepare(&CancellationToken::new())
        .await
        .unwrap_err();
    assert_eq!(
        PreparationFailure::from_core(&failure),
        PreparationFailure::NotFound
    );
    drop(missing);
    let failure = ArtifactCache::new(directory.path(), &spec)
        .unwrap()
        .prepare(&CancellationToken::new())
        .await
        .unwrap_err();
    assert_eq!(
        PreparationFailure::from_core(&failure),
        PreparationFailure::Network
    );
    let corrupt = Origin::new(Reply::Data(vec![0; CONTENT.len()])).await;
    let spec = manifest(&corrupt);
    let failure = ArtifactCache::new(directory.path(), &spec)
        .unwrap()
        .prepare(&CancellationToken::new())
        .await
        .unwrap_err();
    assert_eq!(
        PreparationFailure::from_core(&failure),
        PreparationFailure::Integrity
    );
}

#[tokio::test]
async fn http_status_and_timeout_have_specific_failure_codes() {
    use veles_core::{artifacts::failure::PreparationFailure, error::CoreError};
    for (status, expected) in [
        (403, PreparationFailure::AccessDenied),
        (429, PreparationFailure::RateLimited),
        (503, PreparationFailure::ServerUnavailable),
    ] {
        let server = Router::new().route(
            "/",
            get(move || async move { StatusCode::from_u16(status).unwrap() }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let task = tokio::spawn(async move { axum::serve(listener, server).await.unwrap() });
        let error = reqwest::get(url)
            .await
            .unwrap()
            .error_for_status()
            .unwrap_err()
            .without_url();
        let error = CoreError::caused_by(ErrorCode::ModelUnavailable, "Скрытая диагностика", error);
        assert_eq!(PreparationFailure::from_core(&error), expected);
        task.abort();
        assert!(task.await.is_err());
    }
    let origin = Origin::new(Reply::Interrupted).await;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_millis(50))
        .build()
        .unwrap();
    let failure = match client.get(format!("{}model.bin", origin.url)).send().await {
        Err(error) => error,
        Ok(mut response) => loop {
            match response.chunk().await {
                Ok(Some(_)) => {}
                Ok(None) => panic!("Ответ завершился без ожидаемого тайм-аута"),
                Err(error) => break error,
            }
        },
    };
    let failure = CoreError::caused_by(ErrorCode::ModelUnavailable, "Скрытая диагностика", failure);
    assert_eq!(
        PreparationFailure::from_core(&failure),
        PreparationFailure::Timeout
    );
}
