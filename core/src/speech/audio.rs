use crate::{
    error::{CoreError, ErrorCode, Result},
    speech::contracts::{PCM_FULL_SCALE, SAMPLE_RATE, SAMPLE_WIDTH, WAV_HEADER_BYTES, WavAudio},
};
use std::io::{Cursor, Read};
pub fn pcm_level(samples: &[u8]) -> f64 {
    let mut total = 0.;
    let mut count = 0;
    for value in samples.as_chunks::<SAMPLE_WIDTH>().0 {
        let sample = f64::from(i16::from_le_bytes([value[0], value[1]])) / PCM_FULL_SCALE;
        total += sample * sample;
        count += 1;
    }
    if count == 0 {
        0.
    } else {
        (total / f64::from(count)).sqrt()
    }
}
pub fn validate_spec(spec: hound::WavSpec) -> Result<()> {
    if spec.channels != 1
        || spec.sample_rate != SAMPLE_RATE
        || spec.bits_per_sample != 16
        || spec.sample_format != hound::SampleFormat::Int
    {
        return Err(CoreError::new(
            ErrorCode::UnsupportedAudio,
            "Нужен PCM WAV mono, 16 бит, 16 кГц",
        ));
    }
    Ok(())
}
pub fn pcm_to_wav(samples: &[u8]) -> Result<WavAudio> {
    if samples.is_empty() || !samples.len().is_multiple_of(SAMPLE_WIDTH) {
        return Err(CoreError::new(
            ErrorCode::InvalidAudio,
            "Нужны целые непустые PCM-сэмплы",
        ));
    }
    let mut bytes = Cursor::new(Vec::with_capacity(samples.len() + WAV_HEADER_BYTES));
    let spec = hound::WavSpec {
        channels: 1,
        sample_rate: SAMPLE_RATE,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };
    {
        let mut output = hound::WavWriter::new(&mut bytes, spec).map_err(wav_error)?;
        for value in samples.as_chunks::<SAMPLE_WIDTH>().0 {
            output
                .write_sample(i16::from_le_bytes([value[0], value[1]]))
                .map_err(wav_error)?;
        }
        output.finalize().map_err(wav_error)?;
    }
    Ok(WavAudio {
        content: bytes.into_inner(),
        duration_seconds: samples.len() as f64 / (f64::from(SAMPLE_RATE) * SAMPLE_WIDTH as f64),
        silent: !samples.iter().any(|b| *b != 0),
    })
}
pub fn wav_error(error: hound::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::InvalidAudio,
        "Не удалось прочитать WAV-запись",
        error,
    )
}
pub fn wav_samples(content: &[u8]) -> Result<Vec<i16>> {
    let mut audio = hound::WavReader::new(Cursor::new(content)).map_err(wav_error)?;
    validate_spec(audio.spec())?;
    let samples = audio
        .samples::<i16>()
        .collect::<std::result::Result<Vec<_>, _>>()
        .map_err(wav_error)?;
    if samples.is_empty() {
        return Err(CoreError::new(ErrorCode::InvalidAudio, "Запись пуста"));
    }
    Ok(samples)
}

pub struct AudioLimits {
    pub max_bytes: u64,
    pub max_duration_seconds: f64,
}
pub fn read_wav(path: &std::path::Path, limits: &AudioLimits) -> Result<WavAudio> {
    let file = std::fs::File::open(path).map_err(|e| {
        CoreError::caused_by(ErrorCode::InvalidAudio, "Не удалось прочитать аудиофайл", e)
    })?;
    if !file
        .metadata()
        .map_err(|e| {
            CoreError::caused_by(ErrorCode::InvalidAudio, "Не удалось прочитать аудиофайл", e)
        })?
        .is_file()
    {
        return Err(CoreError::new(
            ErrorCode::InvalidAudio,
            "Нужен обычный аудиофайл",
        ));
    }
    let mut content = Vec::new();
    file.take(limits.max_bytes.saturating_add(1))
        .read_to_end(&mut content)
        .map_err(|e| {
            CoreError::caused_by(ErrorCode::InvalidAudio, "Не удалось прочитать аудиофайл", e)
        })?;
    if content.len() as u64 > limits.max_bytes {
        return Err(CoreError::new(
            ErrorCode::AudioLimitExceeded,
            "Превышен размер аудио",
        ));
    }
    let samples = wav_samples(&content)?;
    let duration_seconds = samples.len() as f64 / f64::from(SAMPLE_RATE);
    if duration_seconds > limits.max_duration_seconds {
        return Err(CoreError::new(
            ErrorCode::AudioLimitExceeded,
            "Превышена длительность аудио",
        ));
    }
    let silent = samples.iter().all(|sample| *sample == 0);
    Ok(WavAudio {
        content,
        duration_seconds,
        silent,
    })
}
