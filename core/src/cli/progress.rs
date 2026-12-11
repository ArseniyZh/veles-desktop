use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::{EventSink, LogEvents, RunEvent},
};
use async_trait::async_trait;
use std::path::PathBuf;

/// Последняя стадия публикуется атомарно отдельно от результата CLI и диагностических логов.
pub struct ProgressFile {
    pub path: PathBuf,
}
#[async_trait]
impl EventSink for ProgressFile {
    async fn publish(&self, event: RunEvent) -> Result<()> {
        if matches!(event, RunEvent::Stage { .. }) {
            let bytes = serde_json::to_vec(&event).map_err(|e| {
                CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка кодирования стадии", e)
            })?;
            let temporary = self.path.with_extension("tmp");
            tokio::fs::write(&temporary, bytes)
                .await
                .map_err(progress_error)?;
            tokio::fs::rename(temporary, &self.path)
                .await
                .map_err(progress_error)?;
        }
        LogEvents.publish(event).await
    }
    fn publish_on_drop(&self, event: RunEvent) {
        LogEvents.publish_on_drop(event);
    }
}
fn progress_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Не удалось опубликовать стадию расшифровки",
        error,
    )
}
