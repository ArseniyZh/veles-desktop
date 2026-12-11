use crate::error::{CoreError, ErrorCode, Result};
use std::path::PathBuf;

pub fn library_path(name: &str, variable: &str) -> Result<PathBuf> {
    if let Some(path) = std::env::var_os(variable) {
        return Ok(path.into());
    }
    let executable = std::env::current_exe().map_err(|e| {
        CoreError::caused_by(ErrorCode::ModelUnavailable, "Не найден каталог Core", e)
    })?;
    let directory = executable
        .parent()
        .ok_or_else(|| CoreError::new(ErrorCode::ModelUnavailable, "Не найден каталог Core"))?;
    let filename = format!(
        "{}{}{}",
        std::env::consts::DLL_PREFIX,
        name,
        std::env::consts::DLL_SUFFIX
    );
    let current = std::env::current_dir().map_err(|e| {
        CoreError::caused_by(
            ErrorCode::ModelUnavailable,
            "Не найден рабочий каталог Core",
            e,
        )
    })?;
    [
        directory.join(&filename),
        directory.join("../Frameworks").join(&filename),
        current.join("runtime/native").join(&filename),
    ]
    .into_iter()
    .find(|p| p.is_file())
    .ok_or_else(|| {
        CoreError::new(
            ErrorCode::ModelUnavailable,
            format!(
                "Библиотека {name} недоступна; выполните make native-runtime или задайте {variable}"
            ),
        )
    })
}
