use super::{
    io::{Input, Output},
    main::{ConsoleEvents, interrupted},
};
use crate::{
    bootstrap::application::CoreApplication,
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::contracts::{
        PCM_BYTES_PER_SECOND, PcmChunk, SAMPLE_WIDTH, SpeechLanguage, StreamEventSink,
    },
};
use std::sync::Arc;
use tokio::sync::{Mutex, mpsc};

// Поток кадров: u32 big-endian; MAX начинает сессию, 0 завершает её,
// остальные значения задают длину PCM. EOF закрывает worker, не границу фразы.
#[derive(Debug, PartialEq)]
enum Frame {
    Start,
    End,
    Audio(usize),
}
impl Frame {
    fn decode(header: [u8; 4], maximum: usize) -> Result<Self> {
        match u32::from_be_bytes(header) {
            u32::MAX => Ok(Self::Start),
            0 => Ok(Self::End),
            size if size as usize <= maximum && (size as usize).is_multiple_of(SAMPLE_WIDTH) => {
                Ok(Self::Audio(size as usize))
            }
            _ => Err(invalid_frame()),
        }
    }
}
fn invalid_frame() -> CoreError {
    CoreError::new(ErrorCode::InvalidAudio, "Некорректный кадр потока диктовки")
}
async fn read_bytes(input: &mut Input, bytes: &mut [u8]) -> Result<bool> {
    let mut offset = 0;
    while offset < bytes.len() {
        let count = input.read(&mut bytes[offset..]).await?;
        if count == 0 {
            return if offset == 0 {
                Ok(false)
            } else {
                Err(invalid_frame())
            };
        }
        offset += count;
    }
    Ok(true)
}
async fn frame(input: &mut Input, maximum: usize) -> Result<Option<Frame>> {
    let mut header = [0; 4];
    if !read_bytes(input, &mut header).await? {
        return Ok(None);
    }
    Frame::decode(header, maximum).map(Some)
}
async fn produce(
    input: &mut Input,
    sender: mpsc::Sender<Result<PcmChunk>>,
    maximum: usize,
) -> Result<()> {
    let mut sequence = 0;
    loop {
        match frame(input, maximum).await? {
            Some(Frame::Audio(size)) => {
                let mut samples = vec![0; size];
                if !read_bytes(input, &mut samples).await? {
                    return Err(invalid_frame());
                }
                sender
                    .send(Ok(PcmChunk { sequence, samples }))
                    .await
                    .map_err(|_| invalid_frame())?;
                sequence += 1;
            }
            Some(Frame::End) => return Ok(()),
            _ => return Err(invalid_frame()),
        }
    }
}
pub(super) async fn run(
    core: &CoreApplication,
    language: Option<SpeechLanguage>,
    context: &ExecutionContext,
) -> Result<i32> {
    let operation = sessions(core, language, context);
    tokio::pin!(operation);
    tokio::select! {
        result = &mut operation => result,
        signal = interrupted() => {
            context.cancellation.cancel();
            signal?;
            Ok(130)
        }
    }
}
async fn sessions(
    core: &CoreApplication,
    language: Option<SpeechLanguage>,
    context: &ExecutionContext,
) -> Result<i32> {
    let recognizer =
        core.speech.streaming.as_ref().ok_or_else(|| {
            CoreError::new(ErrorCode::Configuration, "Потоковый STT не подключён")
        })?;
    let settings = core.settings.stt_streaming.as_ref().ok_or_else(|| {
        CoreError::new(
            ErrorCode::Configuration,
            "Настройки потокового STT отсутствуют",
        )
    })?;
    let mut input = Input::new()?;
    let output = Arc::new(ConsoleEvents(Mutex::new(Output::new()?)));
    recognizer.prepare(context).await?;
    output
        .0
        .lock()
        .await
        .write("{\"kind\":\"ready\"}\n")
        .await?;
    let maximum = (settings.max_chunk_seconds * PCM_BYTES_PER_SECOND as f64) as usize
        / SAMPLE_WIDTH
        * SAMPLE_WIDTH;
    loop {
        match frame(&mut input, maximum).await? {
            None => return Ok(0),
            Some(Frame::Start) => {
                let (sender, receiver) = mpsc::channel(settings.queue_capacity);
                let events: Arc<dyn StreamEventSink> = output.clone();
                // Обе операции принадлежат сессии: отказ одной отменяет вторую,
                // а следующий Start читается только после Final/Ended.
                tokio::try_join!(
                    produce(&mut input, sender, maximum),
                    recognizer.recognize_stream(receiver, language, events, context)
                )?;
            }
            _ => return Err(invalid_frame()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(unix)]
    fn input(bytes: &[u8]) -> Input {
        use std::{
            io::Write,
            os::fd::{AsRawFd, FromRawFd, OwnedFd},
        };
        let mut descriptors = [0; 2];
        assert_eq!(unsafe { libc::pipe(descriptors.as_mut_ptr()) }, 0);
        let read = unsafe { OwnedFd::from_raw_fd(descriptors[0]) };
        let write = unsafe { OwnedFd::from_raw_fd(descriptors[1]) };
        let input = Input::from_fd(read.as_raw_fd()).unwrap();
        let mut write = std::fs::File::from(write);
        write.write_all(bytes).unwrap();
        input
    }
    #[cfg(unix)]
    #[tokio::test]
    async fn framed_session_keeps_audio_and_finishes_without_process_eof() {
        let mut bytes = u32::MAX.to_be_bytes().to_vec();
        bytes.extend(2u32.to_be_bytes());
        bytes.extend([17, 18]);
        bytes.extend(0u32.to_be_bytes());
        bytes.extend(u32::MAX.to_be_bytes());
        let mut input = input(&bytes);
        assert_eq!(frame(&mut input, 8000).await.unwrap(), Some(Frame::Start));
        let (sender, mut receiver) = mpsc::channel(2);
        produce(&mut input, sender, 8000).await.unwrap();
        let chunk = receiver.recv().await.unwrap().unwrap();
        assert_eq!(chunk.sequence, 0);
        assert_eq!(chunk.samples, [17, 18]);
        assert!(receiver.recv().await.is_none());
        assert_eq!(frame(&mut input, 8000).await.unwrap(), Some(Frame::Start));
        assert_eq!(frame(&mut input, 8000).await.unwrap(), None);
    }
    #[cfg(unix)]
    #[tokio::test]
    async fn truncated_and_nested_sessions_are_rejected() {
        for bytes in [vec![0, 0], vec![0, 0, 0, 2, 1], vec![255; 4], vec![]] {
            let mut input = input(&bytes);
            let (sender, _) = mpsc::channel(2);
            assert!(produce(&mut input, sender, 8000).await.is_err());
        }
    }
    #[test]
    fn frame_boundaries_and_limits() {
        assert_eq!(
            Frame::decode(u32::MAX.to_be_bytes(), 8000).unwrap(),
            Frame::Start
        );
        assert_eq!(Frame::decode(0u32.to_be_bytes(), 8000).unwrap(), Frame::End);
        assert_eq!(
            Frame::decode(8000u32.to_be_bytes(), 8000).unwrap(),
            Frame::Audio(8000)
        );
        for size in [1u32, 8001, 8002, u32::MAX - 1] {
            assert!(Frame::decode(size.to_be_bytes(), 8000).is_err());
        }
    }
}
