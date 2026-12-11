use crate::{
    artifacts::{failure::PreparationFailure, progress::PreparationPhase},
    bootstrap::models::{ModelPreparation, ModelProgress, ModelSet},
    cli::{io::Output, main::OutputFormat},
    core::{configuration::LogLevel, paths::model_cache_directory},
    error::{CoreError, ErrorCode, Result},
};
use async_trait::async_trait;
use std::path::PathBuf;
use tokio_util::sync::CancellationToken;

struct ProgressFile(Option<PathBuf>);
#[async_trait]
impl ModelProgress for ProgressFile {
    async fn publish(&self, state: ModelPreparation) -> Result<()> {
        if let Some(path) = &self.0 {
            super::progress::write_json(path, &state).await?;
        }
        Ok(())
    }
}

pub enum Action {
    Check,
    Prepare,
}

pub async fn run(
    action: Action,
    format: OutputFormat,
    progress_path: Option<PathBuf>,
) -> Result<i32> {
    super::main::configure_logging(LogLevel::INFO);
    let outcome = async {
        let root = model_cache_directory()?;
        let models = ModelSet::standard(root.clone())?;
        let cancellation = CancellationToken::new();
        let progress = ProgressFile(progress_path);
        let operation = async {
            match action {
                Action::Check => models.check(&cancellation, &progress).await,
                Action::Prepare => models.prepare(&cancellation, &progress).await,
            }
        };
        tokio::pin!(operation);
        let state = tokio::select! {
            result = &mut operation => result?,
            signal = super::main::interrupted() => {
                cancellation.cancel();
                signal?;
                return Err(CoreError::new(ErrorCode::Cancelled, "Подготовка моделей отменена"));
            }
        };
        Ok::<_, CoreError>((state, root))
    }
    .await;
    let (state, root) = match outcome {
        Ok(result) => result,
        Err(error) => {
            if matches!(format, OutputFormat::Json) {
                #[derive(serde::Serialize)]
                struct Failure {
                    error: PreparationFailure,
                }
                let payload = serde_json::to_string(&Failure {
                    error: PreparationFailure::from_core(&error),
                })
                .map_err(|source| {
                    CoreError::caused_by(
                        ErrorCode::EngineFailed,
                        "Ошибка кодирования причины отказа",
                        source,
                    )
                })?;
                Output::new()?.write(&(payload + "\n")).await?;
            }
            return Err(error);
        }
    };
    let result = match format {
        OutputFormat::Json => serde_json::to_string(&state).map_err(|error| {
            CoreError::caused_by(
                ErrorCode::EngineFailed,
                "Ошибка кодирования готовности моделей",
                error,
            )
        })?,
        OutputFormat::Text => {
            if state.phase != PreparationPhase::Ready {
                return Err(CoreError::new(
                    ErrorCode::ModelUnavailable,
                    "Модели ещё не готовы",
                ));
            }
            // Сохраняем путь GigaAM в stdout для существующих скриптов подготовки.
            let manifest = crate::speech::adapters::gigaam::assets::manifest()?;
            root.join(manifest.id)
                .join(manifest.revision)
                .display()
                .to_string()
        }
    };
    Output::new()?.write(&(result + "\n")).await?;
    Ok(0)
}
