use crate::error::{CoreError, ErrorCode};
use serde::Serialize;
use std::{error::Error, io};

#[derive(Debug, thiserror::Error)]
#[error("Не совпадает размер или контрольная сумма файла модели")]
pub struct InvalidArtifact;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PreparationFailure {
    Network,
    Timeout,
    DiskFull,
    PermissionDenied,
    ServerUnavailable,
    AccessDenied,
    NotFound,
    RateLimited,
    Integrity,
    Cancelled,
    Unknown,
}
impl PreparationFailure {
    /// Коды нужны и при заполненном диске, когда JSON в stdout записать невозможно.
    pub fn exit_code(self) -> u8 {
        match self {
            Self::Network => 20,
            Self::Timeout => 21,
            Self::DiskFull => 22,
            Self::PermissionDenied => 23,
            Self::ServerUnavailable => 24,
            Self::AccessDenied => 25,
            Self::NotFound => 26,
            Self::RateLimited => 27,
            Self::Integrity => 28,
            Self::Cancelled => 130,
            Self::Unknown => 29,
        }
    }
    pub fn from_core(error: &CoreError) -> Self {
        if error.code == ErrorCode::Cancelled {
            return Self::Cancelled;
        }
        let mut cause: Option<&(dyn Error + 'static)> = Some(error);
        while let Some(error) = cause {
            if error.is::<InvalidArtifact>() {
                return Self::Integrity;
            }
            if let Some(io) = error.downcast_ref::<io::Error>() {
                #[cfg(unix)]
                if matches!(io.raw_os_error(), Some(libc::ENOSPC) | Some(libc::EDQUOT)) {
                    return Self::DiskFull;
                }
                match io.kind() {
                    io::ErrorKind::PermissionDenied => return Self::PermissionDenied,
                    io::ErrorKind::TimedOut => return Self::Timeout,
                    _ => {}
                }
            }
            if let Some(http) = error.downcast_ref::<reqwest::Error>() {
                if http.is_timeout() {
                    return Self::Timeout;
                }
                if let Some(status) = http.status() {
                    return match status.as_u16() {
                        401 | 403 => Self::AccessDenied,
                        404 | 410 => Self::NotFound,
                        429 => Self::RateLimited,
                        500..=599 => Self::ServerUnavailable,
                        _ => Self::Unknown,
                    };
                }
                if http.is_connect() || http.is_body() || http.is_request() {
                    return Self::Network;
                }
            }
            cause = error.source();
        }
        Self::Unknown
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn wrapped(error: impl Error + Send + Sync + 'static) -> CoreError {
        CoreError::caused_by(
            ErrorCode::ModelUnavailable,
            "Диагностика, скрытая от UI",
            error,
        )
    }
    #[test]
    fn filesystem_errors_keep_distinct_causes() {
        #[cfg(unix)]
        assert_eq!(
            PreparationFailure::from_core(&wrapped(io::Error::from_raw_os_error(libc::ENOSPC))),
            PreparationFailure::DiskFull
        );
        assert_eq!(
            PreparationFailure::from_core(&wrapped(io::Error::from(
                io::ErrorKind::PermissionDenied
            ))),
            PreparationFailure::PermissionDenied
        );
        assert_eq!(
            PreparationFailure::from_core(&wrapped(io::Error::from(io::ErrorKind::TimedOut))),
            PreparationFailure::Timeout
        );
        assert_eq!(
            PreparationFailure::from_core(&wrapped(InvalidArtifact)),
            PreparationFailure::Integrity
        );
        assert_eq!(
            PreparationFailure::from_core(&wrapped(io::Error::other("Traceback: private details"))),
            PreparationFailure::Unknown
        );
    }
}
