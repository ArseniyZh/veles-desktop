use crate::{
    error::{CoreError, ErrorCode, Result},
    speech::contracts::PCM_FULL_SCALE,
};
use ort::{
    session::Session,
    value::{DynValue, Tensor},
};
use regex::Regex;
use serde::Deserialize;
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::OnceLock,
};
const PREPROCESSOR: &[u8] = include_bytes!("../../../../packaging/assets/gigaam_v3.onnx");
const DECODER_HIDDEN_SIZE: usize = 320;
const FEATURES_SIZE: usize = 64;
#[derive(Deserialize)]
#[serde(default)]
struct ModelConfig {
    features_size: usize,
    max_tokens_per_step: usize,
}
impl Default for ModelConfig {
    fn default() -> Self {
        Self {
            features_size: FEATURES_SIZE,
            max_tokens_per_step: 3,
        }
    }
}
impl ModelConfig {
    fn load(directory: &Path) -> Result<Self> {
        let config_path = directory.join("config.json");
        let config: ModelConfig =
            serde_json::from_slice(&std::fs::read(config_path).map_err(|e| {
                CoreError::caused_by(
                    ErrorCode::ModelUnavailable,
                    "Не найден config.json GigaAM",
                    e,
                )
            })?)
            .map_err(|e| {
                CoreError::caused_by(
                    ErrorCode::ModelUnavailable,
                    "Некорректный config.json GigaAM",
                    e,
                )
            })?;
        if config.features_size != FEATURES_SIZE
            || config.max_tokens_per_step == 0
            || config.max_tokens_per_step > 32
        {
            return Err(model_error("Некорректные параметры GigaAM-v3"));
        }
        Ok(config)
    }
}
struct FloatTensor {
    shape: Vec<i64>,
    values: Vec<f32>,
}
fn floats(value: &DynValue) -> Result<FloatTensor> {
    let (shape, data) = value.try_extract_tensor::<f32>().map_err(ort_error)?;
    Ok(FloatTensor {
        shape: shape.to_vec(),
        values: data.to_vec(),
    })
}
fn ort_error(error: impl Into<ort::Error>) -> CoreError {
    CoreError::caused_by(
        ErrorCode::EngineFailed,
        "Ошибка выполнения ONNX; подробности в причине ошибки",
        error.into(),
    )
}
fn model_error(message: &str) -> CoreError {
    CoreError::new(ErrorCode::ModelUnavailable, message)
}

pub fn library_path() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("ORT_DYLIB_PATH") {
        return Ok(path.into());
    }
    let executable = std::env::current_exe().map_err(|e| {
        CoreError::caused_by(ErrorCode::ModelUnavailable, "Не найден каталог Core", e)
    })?;
    let directory = executable
        .parent()
        .ok_or_else(|| model_error("Не найден каталог Core"))?;
    let name = if cfg!(target_os = "macos") {
        "libonnxruntime.dylib"
    } else if cfg!(target_os = "windows") {
        "onnxruntime.dll"
    } else {
        "libonnxruntime.so"
    };
    let bundled = [
        directory.join(name),
        directory.join("../Frameworks").join(name),
    ];
    if let Some(path) = bundled.into_iter().find(|path| path.is_file()) {
        return Ok(path);
    }
    let candidate = std::env::current_dir()
        .map_err(|error| {
            CoreError::caused_by(
                ErrorCode::ModelUnavailable,
                "Не удалось определить рабочий каталог Core",
                error,
            )
        })?
        .join("runtime/native")
        .join(name);
    if candidate.is_file() {
        Ok(candidate)
    } else {
        Err(model_error(
            "Библиотека ONNX Runtime недоступна; задайте ORT_DYLIB_PATH или выполните make native-runtime",
        ))
    }
}
fn load_vocabulary(directory: &Path) -> Result<(BTreeMap<usize, String>, usize)> {
    let content =
        std::fs::read_to_string(directory.join("v3_e2e_rnnt_vocab.txt")).map_err(|e| {
            CoreError::caused_by(ErrorCode::ModelUnavailable, "Недоступен словарь GigaAM", e)
        })?;
    let mut vocab = BTreeMap::new();
    for line in content.lines() {
        let (token, index) = line
            .rsplit_once(' ')
            .ok_or_else(|| model_error("Некорректный словарь GigaAM"))?;
        let index = index.parse::<usize>().map_err(|e| {
            CoreError::caused_by(
                ErrorCode::ModelUnavailable,
                "Некорректный индекс словаря",
                e,
            )
        })?;
        if vocab.insert(index, token.replace('▁', " ")).is_some() {
            return Err(model_error("Повторный индекс словаря GigaAM"));
        }
    }
    let blank = vocab
        .iter()
        .find_map(|(&id, word)| (word == "<blk>").then_some(id))
        .ok_or_else(|| model_error("Нет blank-токена GigaAM"))?;
    Ok((vocab, blank))
}
struct DecoderCache {
    values: Vec<f32>,
    hidden: Vec<f32>,
    cell: Vec<f32>,
}
pub struct GigaAmModel {
    preprocessor: Session,
    encoder: Session,
    decoder: Session,
    joint: Session,
    vocab: BTreeMap<usize, String>,
    blank: usize,
    max_tokens: usize,
}
impl GigaAmModel {
    pub fn load(directory: &Path, threads: usize) -> Result<Self> {
        ort::init_from(library_path()?)
            .map_err(ort_error)?
            .with_name("Veles Core")
            .commit();
        let cpu_session_builder = || {
            Session::builder()
                .map_err(ort_error)?
                .with_execution_providers([ort::ep::CPU::default()
                    .with_arena_allocator(true)
                    .build()])
                .map_err(ort_error)?
                .with_auto_device(ort::session::builder::AutoDevicePolicy::PreferCPU)
                .map_err(ort_error)?
                .with_intra_threads(threads)
                .map_err(ort_error)?
                .with_inter_threads(1)
                .map_err(ort_error)
        };
        let session = |path: PathBuf| -> Result<Session> {
            cpu_session_builder()?
                .commit_from_file(path)
                .map_err(ort_error)
        };
        let preprocessor = cpu_session_builder()?
            .commit_from_memory(PREPROCESSOR)
            .map_err(ort_error)?;
        let encoder = session(directory.join("v3_e2e_rnnt_encoder.onnx"))?;
        let decoder = session(directory.join("v3_e2e_rnnt_decoder.onnx"))?;
        let joint = session(directory.join("v3_e2e_rnnt_joint.onnx"))?;
        let config = ModelConfig::load(directory)?;
        let (vocab, blank) = load_vocabulary(directory)?;
        Ok(Self {
            preprocessor,
            encoder,
            decoder,
            joint,
            vocab,
            blank,
            max_tokens: config.max_tokens_per_step,
        })
    }
    pub fn recognize(&mut self, samples: Vec<i16>) -> Result<String> {
        let (encoded, frames) = self.encode(samples)?;
        let tokens = self.decode(encoded, frames)?;
        self.detokenize(tokens)
    }
    fn encode(&mut self, samples: Vec<i16>) -> Result<(FloatTensor, usize)> {
        let length = samples.len();
        let waveform: Vec<f32> = samples
            .into_iter()
            .map(|v| f32::from(v) / PCM_FULL_SCALE as f32)
            .collect();
        let outputs = self.preprocessor.run(ort::inputs![
            "waveforms" => Tensor::from_array(([1, length], waveform)).map_err(ort_error)?,
            "waveforms_lens" => Tensor::from_array(([1], vec![length as i64])).map_err(ort_error)?,
        ]).map_err(ort_error)?;
        let features = floats(&outputs["features"])?;
        let (_, feature_lengths) = outputs["features_lens"]
            .try_extract_tensor::<i64>()
            .map_err(ort_error)?;
        let feature_lengths = feature_lengths.to_vec();
        drop(outputs);
        let outputs = self.encoder.run(ort::inputs![
            "audio_signal" => Tensor::from_array((features.shape, features.values)).map_err(ort_error)?,
            "length" => Tensor::from_array(([1], feature_lengths)).map_err(ort_error)?,
        ]).map_err(ort_error)?;
        let encoded = floats(&outputs["encoded"])?;
        let (_, lengths) = outputs["encoded_len"]
            .try_extract_tensor::<i32>()
            .map_err(ort_error)?;
        let frames = usize::try_from(
            *lengths
                .first()
                .ok_or_else(|| model_error("Нет длины encoder"))?,
        )
        .map_err(|e| {
            CoreError::caused_by(ErrorCode::EngineFailed, "Некорректная длина encoder", e)
        })?;
        drop(outputs);
        if encoded.shape.len() != 3
            || encoded.shape[0] != 1
            || encoded.shape[1] <= 0
            || encoded.shape[2] < frames as i64
        {
            return Err(model_error("Некорректная форма результата encoder"));
        }
        Ok((encoded, frames))
    }
    fn decode(&mut self, encoded: FloatTensor, frames: usize) -> Result<Vec<usize>> {
        let dimensions = encoded.shape[1] as usize;
        let total_frames = encoded.shape[2] as usize;
        let mut hidden = vec![0f32; DECODER_HIDDEN_SIZE];
        let mut cell = vec![0f32; DECODER_HIDDEN_SIZE];
        let mut cache: Option<DecoderCache> = None;
        let mut previous = self.blank;
        let mut tokens = Vec::new();
        for time in 0..frames {
            let mut emitted = 0;
            loop {
                if cache.is_none() {
                    let outputs = self.decoder.run(ort::inputs![
                        "x" => Tensor::from_array(([1, 1], vec![previous as i64])).map_err(ort_error)?,
                        "h.1" => Tensor::from_array(([1, 1, DECODER_HIDDEN_SIZE], hidden.clone())).map_err(ort_error)?,
                        "c.1" => Tensor::from_array(([1, 1, DECODER_HIDDEN_SIZE], cell.clone())).map_err(ort_error)?,
                    ]).map_err(ort_error)?;
                    cache = Some(DecoderCache {
                        values: floats(&outputs["dec"])?.values,
                        hidden: floats(&outputs["h"])?.values,
                        cell: floats(&outputs["c"])?.values,
                    });
                }
                let decoder = cache
                    .as_ref()
                    .ok_or_else(|| model_error("Нет состояния decoder"))?;
                let frame: Vec<f32> = (0..dimensions)
                    .map(|d| encoded.values[d * total_frames + time])
                    .collect();
                let outputs = self.joint.run(ort::inputs![
                    "enc" => Tensor::from_array(([1, dimensions, 1], frame)).map_err(ort_error)?,
                    "dec" => Tensor::from_array(([1, DECODER_HIDDEN_SIZE, 1], decoder.values.clone())).map_err(ort_error)?,
                ]).map_err(ort_error)?;
                let logits = floats(&outputs["joint"])?;
                if logits.values.is_empty()
                    || logits.values.len() > self.vocab.len()
                    || logits.values.iter().any(|v| !v.is_finite())
                {
                    return Err(model_error("Некорректный результат joint"));
                }
                // NumPy argmax выбирает первый максимум; сохраняем тот же порядок при равных logits.
                let token = logits
                    .values
                    .iter()
                    .enumerate()
                    .fold((0, f32::NEG_INFINITY), |best, (i, &v)| {
                        if v > best.1 { (i, v) } else { best }
                    })
                    .0;
                if token == self.blank {
                    break;
                }
                let state = cache
                    .take()
                    .ok_or_else(|| model_error("Нет состояния decoder"))?;
                hidden = state.hidden;
                cell = state.cell;
                previous = token;
                tokens.push(token);
                emitted += 1;
                if emitted == self.max_tokens {
                    break;
                }
            }
        }
        Ok(tokens)
    }
    fn detokenize(&self, tokens: Vec<usize>) -> Result<String> {
        let mut text = String::new();
        for token in tokens {
            text.push_str(
                self.vocab
                    .get(&token)
                    .ok_or_else(|| model_error("Токен отсутствует в словаре"))?,
            );
        }
        static SPACES: OnceLock<Regex> = OnceLock::new();
        let spaces = SPACES.get_or_init(|| {
            Regex::new(r"\A\s|\s\B|(\s)\b").expect("постоянное корректное выражение")
        });
        Ok(spaces
            .replace_all(
                &text,
                |captures: &regex::Captures<'_>| if captures.get(1).is_some() { " " } else { "" },
            )
            .into_owned())
    }
}
