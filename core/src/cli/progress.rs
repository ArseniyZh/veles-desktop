use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::{EventSink, LogEvents, RunEvent},
};
use async_trait::async_trait;
use std::path::{Path, PathBuf};

/// Последняя стадия публикуется атомарно отдельно от результата CLI и диагностических логов.
pub struct ProgressFile {
    pub path: PathBuf,
}
#[async_trait]
impl EventSink for ProgressFile {
    async fn publish(&self, event: RunEvent) -> Result<()> {
        if matches!(event, RunEvent::Stage { .. }) {
            write_json(&self.path, &event).await?;
        }
        LogEvents.publish(event).await
    }
    fn publish_on_drop(&self, event: RunEvent) {
        LogEvents.publish_on_drop(event);
    }
}
pub async fn write_json(path: &Path, value: &impl serde::Serialize) -> Result<()> {
    let bytes = serde_json::to_vec(value).map_err(|e| {
        CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка кодирования прогресса", e)
    })?;
    let mut temporary = path.as_os_str().to_os_string();
    temporary.push(".tmp");
    let temporary = PathBuf::from(temporary);
    tokio::fs::write(&temporary, bytes)
        .await
        .map_err(progress_error)?;
    tokio::fs::rename(temporary, path)
        .await
        .map_err(progress_error)
}
fn progress_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Не удалось опубликовать прогресс Core",
        error,
    )
}

#[cfg(test)]
mod tests {
    use super::write_json;
    use std::io::Read;

    #[tokio::test]
    async fn atomic_progress_keeps_open_readers_on_the_previous_event() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("progress.tmp");
        std::fs::write(&path, "previous event").unwrap();
        let mut reader = std::fs::File::open(&path).unwrap();
        write_json(&path, &vec!["next event"]).await.unwrap();
        let mut previous = String::new();
        reader.read_to_string(&mut previous).unwrap();
        assert_eq!(previous, "previous event");
        assert_eq!(std::fs::read_to_string(path).unwrap(), "[\"next event\"]");
    }
}
