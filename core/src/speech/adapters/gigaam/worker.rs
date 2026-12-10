use crate::{
    error::{CoreError, ErrorCode, Result},
    speech::{
        adapters::gigaam::{connection::MAX_AUDIO_BYTES, inference::GigaAmModel},
        audio::wav_samples,
    },
};
use std::{
    io::{Read, Write},
    path::Path,
};
fn ipc_error(error: std::io::Error) -> CoreError {
    CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка IPC GigaAM", error)
}
pub fn run(directory: &Path, threads: usize) -> Result<()> {
    let mut model = GigaAmModel::load(directory, threads)?;
    let mut input = std::io::stdin().lock();
    let mut output = std::io::stdout().lock();
    output.write_all(b"ready\n").map_err(ipc_error)?;
    output.flush().map_err(ipc_error)?;
    loop {
        let mut header = [0u8; 4];
        if input.read(&mut header[..1]).map_err(ipc_error)? == 0 {
            return Ok(());
        }
        input.read_exact(&mut header[1..]).map_err(ipc_error)?;
        let size = u32::from_be_bytes(header) as usize;
        if size == 0 || size > MAX_AUDIO_BYTES {
            return Err(CoreError::new(
                ErrorCode::InvalidAudio,
                "Некорректный размер аудио в IPC GigaAM",
            ));
        }
        let mut bytes = vec![0; size];
        input.read_exact(&mut bytes).map_err(ipc_error)?;
        let text = model.recognize(wav_samples(&bytes)?)?;
        let reply = serde_json::to_string(&text).map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка сериализации GigaAM", e)
        })?;
        output.write_all(reply.as_bytes()).map_err(ipc_error)?;
        output.write_all(b"\n").map_err(ipc_error)?;
        output.flush().map_err(ipc_error)?;
    }
}
