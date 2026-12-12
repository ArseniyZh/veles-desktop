use crate::error::{CoreError, ErrorCode, Result};
#[cfg(not(unix))]
use tokio::io::AsyncWriteExt;
fn io_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка ввода-вывода CLI", error)
}
#[cfg(unix)]
mod unix {
    use std::{
        fs::File,
        io,
        os::fd::{AsRawFd, FromRawFd},
    };
    use tokio::{
        io::unix::AsyncFd,
        io::{AsyncReadExt, AsyncWriteExt},
    };
    struct Descriptor {
        file: File,
        flags: i32,
    }
    impl AsRawFd for Descriptor {
        fn as_raw_fd(&self) -> i32 {
            self.file.as_raw_fd()
        }
    }
    impl Drop for Descriptor {
        fn drop(&mut self) {
            // dup разделяет флаги с исходным дескриптором; восстанавливаем их перед закрытием.
            if unsafe { libc::fcntl(self.as_raw_fd(), libc::F_SETFL, self.flags) } < 0 {
                tracing::error!(error=?io::Error::last_os_error(),"Не удалось восстановить флаги CLI-дескриптора");
            }
        }
    }
    pub struct NativeIo {
        descriptor: Option<AsyncFd<Descriptor>>,
        file: Option<tokio::fs::File>,
    }
    impl NativeIo {
        pub fn new(fd: i32) -> io::Result<Self> {
            // Копия принадлежит нам; CLOEXEC не даёт worker унаследовать pipe вызывающего процесса.
            let duplicate = unsafe { libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 0) };
            if duplicate < 0 {
                return Err(io::Error::last_os_error());
            }
            let file = unsafe { File::from_raw_fd(duplicate) };
            if file.metadata()?.is_file() {
                return Ok(Self {
                    descriptor: None,
                    file: Some(tokio::fs::File::from_std(file)),
                });
            }
            let flags = unsafe { libc::fcntl(duplicate, libc::F_GETFL) };
            if flags < 0 {
                return Err(io::Error::last_os_error());
            }
            if unsafe { libc::fcntl(duplicate, libc::F_SETFL, flags | libc::O_NONBLOCK) } < 0 {
                return Err(io::Error::last_os_error());
            }
            // Дескриптор принадлежит NativeIo и нигде больше не зарегистрирован.
            let descriptor = unsafe { AsyncFd::register(Descriptor { file, flags }) }
                .map_err(std::io::Error::from)?;
            Ok(Self {
                descriptor: Some(descriptor),
                file: None,
            })
        }
        pub async fn read(&mut self, bytes: &mut [u8]) -> io::Result<usize> {
            if let Some(file) = &mut self.file {
                return file.read(bytes).await;
            }
            let fd = self
                .descriptor
                .as_ref()
                .ok_or_else(|| io::Error::other("нет дескриптора"))?;
            loop {
                let mut ready = fd.readable().await?;
                match ready.try_io(|inner| {
                    let n = unsafe {
                        libc::read(inner.as_raw_fd(), bytes.as_mut_ptr().cast(), bytes.len())
                    };
                    if n < 0 {
                        Err(io::Error::last_os_error())
                    } else {
                        Ok(n as usize)
                    }
                }) {
                    Ok(Err(e)) if e.kind() == io::ErrorKind::Interrupted => continue,
                    Ok(result) => return result,
                    Err(_) => continue,
                }
            }
        }
        pub async fn write_all(&mut self, mut bytes: &[u8]) -> io::Result<()> {
            if let Some(file) = &mut self.file {
                file.write_all(bytes).await?;
                return file.flush().await;
            }
            let fd = self
                .descriptor
                .as_ref()
                .ok_or_else(|| io::Error::other("нет дескриптора"))?;
            while !bytes.is_empty() {
                let mut ready = fd.writable().await?;
                match ready.try_io(|inner| {
                    let n = unsafe {
                        libc::write(inner.as_raw_fd(), bytes.as_ptr().cast(), bytes.len())
                    };
                    if n < 0 {
                        Err(io::Error::last_os_error())
                    } else {
                        Ok(n as usize)
                    }
                }) {
                    Ok(Ok(0)) => return Err(io::ErrorKind::WriteZero.into()),
                    Ok(Ok(n)) => bytes = &bytes[n..],
                    Ok(Err(e)) if e.kind() == io::ErrorKind::Interrupted => continue,
                    Ok(Err(e)) => return Err(e),
                    Err(_) => continue,
                }
            }
            Ok(())
        }
    }
    #[cfg(test)]
    mod tests {
        use super::NativeIo;
        use std::{
            os::fd::{AsRawFd, FromRawFd, OwnedFd},
            time::Duration,
        };
        #[tokio::test(flavor = "current_thread")]
        async fn full_pipe_yields_and_drop_restores_flags() {
            let mut descriptors = [0; 2];
            assert_eq!(unsafe { libc::pipe(descriptors.as_mut_ptr()) }, 0);
            let _read = unsafe { OwnedFd::from_raw_fd(descriptors[0]) };
            let _write = unsafe { OwnedFd::from_raw_fd(descriptors[1]) };
            let flags = unsafe { libc::fcntl(descriptors[1], libc::F_GETFL) };
            let mut output = NativeIo::new(descriptors[1]).unwrap();
            let copy = output.descriptor.as_ref().unwrap().as_raw_fd();
            assert_ne!(
                unsafe { libc::fcntl(copy, libc::F_GETFD) } & libc::FD_CLOEXEC,
                0
            );
            let bytes = vec![0; 4 * 1024 * 1024];
            let pending = output.write_all(&bytes);
            assert!(
                tokio::time::timeout(Duration::from_millis(30), pending)
                    .await
                    .is_err()
            );
            drop(output);
            assert_eq!(
                unsafe { libc::fcntl(descriptors[1], libc::F_GETFL) } & libc::O_NONBLOCK,
                flags & libc::O_NONBLOCK
            );
        }
    }
}
#[cfg(unix)]
pub struct Output(unix::NativeIo);
#[cfg(not(unix))]
pub struct Output(tokio::io::Stdout);
impl Output {
    pub fn new() -> Result<Self> {
        #[cfg(unix)]
        {
            Ok(Self(
                unix::NativeIo::new(libc::STDOUT_FILENO).map_err(io_error)?,
            ))
        }
        #[cfg(not(unix))]
        {
            Ok(Self(tokio::io::stdout()))
        }
    }
    pub async fn write(&mut self, text: &str) -> Result<()> {
        self.0.write_all(text.as_bytes()).await.map_err(io_error)?;
        #[cfg(not(unix))]
        self.0.flush().await.map_err(io_error)?;
        Ok(())
    }
}
#[cfg(unix)]
pub struct Input(unix::NativeIo);
#[cfg(not(unix))]
pub struct Input;
impl Input {
    #[cfg(all(test, unix))]
    pub(super) fn from_fd(fd: i32) -> Result<Self> {
        Ok(Self(unix::NativeIo::new(fd).map_err(io_error)?))
    }

    pub fn new() -> Result<Self> {
        use std::io::IsTerminal;
        if std::io::stdin().is_terminal() {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Передайте PCM mono, 16 бит, 16 кГц через pipe в stdin",
            ));
        }
        #[cfg(unix)]
        {
            Ok(Self(
                unix::NativeIo::new(libc::STDIN_FILENO).map_err(io_error)?,
            ))
        }
        #[cfg(not(unix))]
        {
            Err(CoreError::new(
                ErrorCode::Configuration,
                "На этой платформе stdin должен быть доступным POSIX pipe",
            ))
        }
    }
    pub async fn read(&mut self, bytes: &mut [u8]) -> Result<usize> {
        #[cfg(unix)]
        {
            self.0.read(bytes).await.map_err(io_error)
        }
        #[cfg(not(unix))]
        {
            let _ = bytes;
            Err(CoreError::new(
                ErrorCode::Configuration,
                "Поток stdin недоступен",
            ))
        }
    }
}
