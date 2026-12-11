use super::super::native;
use crate::{
    error::{CoreError, ErrorCode, Result},
    speech::{
        audio::{validate_spec, wav_error},
        contracts::{PCM_FULL_SCALE, SAMPLE_RATE},
        recording_workflow::contracts::{MAX_RECORDING_SECONDS, SpeakerInterval, SpeakerTimeline},
    },
};
use libloading::{Library, Symbol};
use std::{
    ffi::{CString, c_char, c_void},
    path::Path,
};

// ABI закреплён за sherpa-onnx 2.0.4, поставляемым scripts/diarization-runtime.sh.
#[repr(C)]
struct Pyannote {
    model: *const c_char,
    window_shift_ratio: f32,
}
#[repr(C)]
struct Segmentation {
    pyannote: Pyannote,
    num_threads: i32,
    debug: i32,
    provider: *const c_char,
}
#[repr(C)]
struct Embedding {
    model: *const c_char,
    num_threads: i32,
    debug: i32,
    provider: *const c_char,
}
#[repr(C)]
struct Clustering {
    num_clusters: i32,
    threshold: f32,
    compute_confidence: i32,
}
#[repr(C)]
struct Configuration {
    segmentation: Segmentation,
    embedding: Embedding,
    clustering: Clustering,
    min_duration_on: f32,
    min_duration_off: f32,
}
#[repr(C)]
struct NativeSegment {
    start: f32,
    end: f32,
    speaker: i32,
    confidence: f32,
}
type Destroy = unsafe extern "C" fn(*const c_void);
struct Handle<'a> {
    pointer: *const c_void,
    destroy: Symbol<'a, Destroy>,
}
impl Drop for Handle<'_> {
    fn drop(&mut self) {
        // Handle создаётся только для ненулевого указателя и живёт меньше Library.
        unsafe { (self.destroy)(self.pointer) }
    }
}
const MIN_SPEECH_SECONDS: f32 = 0.1;
const MERGE_GAP_SECONDS: f32 = 0.3;
const CLUSTER_DISTANCE: f32 = 0.5;
const SEGMENTATION_WINDOW_SHIFT: f32 = 0.1;

pub fn run(audio: &Path, segmentation: &Path, embedding: &Path, threads: usize) -> Result<()> {
    let mut wav = hound::WavReader::open(audio).map_err(wav_error)?;
    validate_spec(wav.spec())?;
    let count = wav.duration();
    if count == 0 || count > MAX_RECORDING_SECONDS * SAMPLE_RATE {
        return Err(CoreError::new(
            ErrorCode::AudioLimitExceeded,
            "Для диаризации нужна запись не длиннее двух часов",
        ));
    }
    let samples = wav
        .samples::<i16>()
        .map(|s| {
            s.map(|v| f32::from(v) / PCM_FULL_SCALE as f32)
                .map_err(wav_error)
        })
        .collect::<Result<Vec<_>>>()?;
    if samples.len() != count as usize {
        return Err(CoreError::new(
            ErrorCode::InvalidAudio,
            "Неполные данные WAV диаризации",
        ));
    }
    let timeline = if samples.iter().all(|s| *s == 0.) {
        SpeakerTimeline::default()
    } else {
        infer(&samples, segmentation, embedding, threads)?
    };
    serde_json::to_writer(std::io::stdout().lock(), &timeline)
        .map_err(|e| CoreError::caused_by(ErrorCode::EngineFailed, "Ошибка вывода диаризации", e))
}
fn model_path(path: &Path) -> Result<CString> {
    CString::new(
        path.to_str().ok_or_else(|| {
            CoreError::new(ErrorCode::Configuration, "Путь модели должен быть UTF-8")
        })?,
    )
    .map_err(|e| CoreError::caused_by(ErrorCode::Configuration, "Недопустимый путь модели", e))
}
fn infer(
    samples: &[f32],
    segmentation: &Path,
    embedding: &Path,
    threads: usize,
) -> Result<SpeakerTimeline> {
    let segmentation = model_path(segmentation)?;
    let embedding = model_path(embedding)?;
    let threads = i32::try_from(threads).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, "Недопустимое число потоков", e)
    })?;
    let provider = c"cpu";
    let config = Configuration {
        segmentation: Segmentation {
            pyannote: Pyannote {
                model: segmentation.as_ptr(),
                window_shift_ratio: SEGMENTATION_WINDOW_SHIFT,
            },
            num_threads: threads,
            debug: 0,
            provider: provider.as_ptr(),
        },
        embedding: Embedding {
            model: embedding.as_ptr(),
            num_threads: threads,
            debug: 0,
            provider: provider.as_ptr(),
        },
        clustering: Clustering {
            num_clusters: -1,
            threshold: CLUSTER_DISTANCE,
            compute_confidence: 0,
        },
        min_duration_on: MIN_SPEECH_SECONDS,
        min_duration_off: MERGE_GAP_SECONDS,
    };
    // Загружаем только закреплённую библиотеку из bundle/runtime; строки и PCM живут до конца вызова.
    unsafe {
        let library = Library::new(native::library_path(
            "sherpa-onnx-c-api",
            "SHERPA_ONNX_DYLIB_PATH",
        )?)
        .map_err(library_error)?;
        let create: Symbol<unsafe extern "C" fn(*const Configuration) -> *const c_void> = library
            .get(b"SherpaOnnxCreateOfflineSpeakerDiarization\0")
            .map_err(library_error)?;
        let destroy = library
            .get(b"SherpaOnnxDestroyOfflineSpeakerDiarization\0")
            .map_err(library_error)?;
        let process: Symbol<unsafe extern "C" fn(*const c_void, *const f32, i32) -> *const c_void> =
            library
                .get(b"SherpaOnnxOfflineSpeakerDiarizationProcess\0")
                .map_err(library_error)?;
        let destroy_result = library
            .get(b"SherpaOnnxOfflineSpeakerDiarizationDestroyResult\0")
            .map_err(library_error)?;
        let length: Symbol<unsafe extern "C" fn(*const c_void) -> i32> = library
            .get(b"SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments\0")
            .map_err(library_error)?;
        let sort: Symbol<unsafe extern "C" fn(*const c_void) -> *const NativeSegment> = library
            .get(b"SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime\0")
            .map_err(library_error)?;
        let destroy_segments = library
            .get(b"SherpaOnnxOfflineSpeakerDiarizationDestroySegment\0")
            .map_err(library_error)?;
        let pointer = create(&config);
        if pointer.is_null() {
            return Err(CoreError::new(
                ErrorCode::ModelUnavailable,
                "Не удалось загрузить модели диаризации",
            ));
        }
        let diarizer = Handle { pointer, destroy };
        let pointer = process(diarizer.pointer, samples.as_ptr(), samples.len() as i32);
        if pointer.is_null() {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Не удалось определить спикеров",
            ));
        }
        let result = Handle {
            pointer,
            destroy: destroy_result,
        };
        let count = length(result.pointer);
        if count == 0 {
            return Ok(SpeakerTimeline::default());
        }
        if count < 0 || count as usize > samples.len() {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Недопустимое число интервалов диаризации",
            ));
        }
        let pointer = sort(result.pointer);
        if pointer.is_null() {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Нет интервалов диаризации",
            ));
        }
        let _segments = Handle {
            pointer: pointer.cast(),
            destroy: destroy_segments,
        };
        let intervals = std::slice::from_raw_parts(pointer, count as usize)
            .iter()
            .map(|s| {
                Ok(SpeakerInterval {
                    start_seconds: f64::from(s.start),
                    end_seconds: f64::from(s.end),
                    speaker_id: u32::try_from(s.speaker).map_err(|e| {
                        CoreError::caused_by(
                            ErrorCode::EngineFailed,
                            "Недопустимый номер спикера",
                            e,
                        )
                    })?,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        Ok(SpeakerTimeline { intervals })
    }
}
fn library_error(error: libloading::Error) -> CoreError {
    CoreError::caused_by(
        ErrorCode::ModelUnavailable,
        "Не удалось загрузить библиотеку диаризации",
        error,
    )
}
