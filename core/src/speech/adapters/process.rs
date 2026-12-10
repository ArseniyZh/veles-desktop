use crate::error::{CoreError, ErrorCode, Result};
use std::{path::Path, process::Stdio, time::Duration};
use tokio::process::{Child, Command};
pub enum ProcessOutput {
    Pipe,
    Discard,
}
pub fn spawn(executable: &Path, args: &[String], output: ProcessOutput) -> Result<Child> {
    Command::new(executable)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(match output {
            ProcessOutput::Pipe => Stdio::piped(),
            ProcessOutput::Discard => Stdio::null(),
        })
        .stderr(Stdio::inherit())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::ModelUnavailable,
                "Не удалось запустить локальный STT-движок",
                e,
            )
        })
}
pub async fn stop(child: &mut Child, seconds: f64) -> Result<()> {
    if child
        .try_wait()
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::EngineFailed,
                "Не удалось проверить процесс модели",
                e,
            )
        })?
        .is_none()
    {
        #[cfg(unix)]
        if let Some(pid) = child.id() {
            // PID получен от принадлежащего нам Child; SIGTERM позволяет штатно закрыть движок.
            let result = unsafe { libc::kill(pid as libc::pid_t, libc::SIGTERM) };
            if result != 0 {
                let error = std::io::Error::last_os_error();
                if error.raw_os_error() != Some(libc::ESRCH) {
                    return Err(CoreError::caused_by(
                        ErrorCode::EngineFailed,
                        "Не удалось остановить модель",
                        error,
                    ));
                }
            }
        }
        #[cfg(not(unix))]
        child.start_kill().map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось остановить модель", e)
        })?;
        match tokio::time::timeout(Duration::from_secs_f64(seconds), child.wait()).await {
            Ok(result) => {
                result.map_err(|e| {
                    CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось дождаться модели", e)
                })?;
                return Ok(());
            }
            Err(_) => child.kill().await.map_err(|e| {
                CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось завершить модель", e)
            })?,
        }
    }
    child.wait().await.map_err(|e| {
        CoreError::caused_by(ErrorCode::EngineFailed, "Не удалось дождаться модели", e)
    })?;
    Ok(())
}

pub trait ChildOwner {
    fn child_mut(&mut self) -> &mut Child;
    fn mark_aborted(&mut self);
}
/// При отмене future процесс убивается; владелец сохраняет Child до штатного wait.
pub struct KillOnCancel<'a, T: ChildOwner> {
    guard: tokio::sync::MutexGuard<'a, Option<T>>,
    armed: bool,
}
impl<'a, T: ChildOwner> KillOnCancel<'a, T> {
    pub fn new(guard: tokio::sync::MutexGuard<'a, Option<T>>) -> Self {
        Self { guard, armed: true }
    }
    pub fn disarm(&mut self) {
        self.armed = false;
    }
}
impl<T: ChildOwner> std::ops::Deref for KillOnCancel<'_, T> {
    type Target = Option<T>;
    fn deref(&self) -> &Self::Target {
        &self.guard
    }
}
impl<T: ChildOwner> std::ops::DerefMut for KillOnCancel<'_, T> {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.guard
    }
}
impl<T: ChildOwner> Drop for KillOnCancel<'_, T> {
    fn drop(&mut self) {
        if self.armed
            && let Some(owner) = self.guard.as_mut()
        {
            owner.mark_aborted();
            if let Err(error) = owner.child_mut().start_kill() {
                tracing::error!(error=?error,"Ошибка отмены процесса модели");
            }
        }
    }
}
