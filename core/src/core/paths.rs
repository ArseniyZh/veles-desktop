use crate::error::{CoreError, ErrorCode, Result};
use std::path::{Path, PathBuf};

pub fn model_cache_directory() -> Result<PathBuf> {
    if let Some(directory) = std::env::var_os("VELES_MODELS_DIR") {
        let path = PathBuf::from(directory);
        if path.as_os_str().is_empty() {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Каталог кеша моделей пуст",
            ));
        }
        return std::path::absolute(path).map_err(|error| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Не удалось определить каталог кеша",
                error,
            )
        });
    }
    let home = std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .ok_or_else(|| {
            CoreError::new(
                ErrorCode::Configuration,
                "Не найден домашний каталог для моделей",
            )
        })?;
    Ok(default_model_cache(Path::new(&home)))
}

pub fn default_model_cache(home: &Path) -> PathBuf {
    #[cfg(target_os = "macos")]
    let base = home.join("Library/Caches/Veles");
    #[cfg(target_os = "windows")]
    let base = home.join("AppData/Local/Veles/Cache");
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    let base = home.join(".cache/veles");
    base.join("models")
}
