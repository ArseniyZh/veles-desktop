use crate::error::{CoreError, ErrorCode, Result};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    fmt, fs,
    io::Write,
    net::SocketAddr,
    path::{Path, PathBuf},
};
use yaml_rust2::parser::{Event, EventReceiver, Parser};

pub const RUNTIME_ENV_KEY: &str = "VELES_CORE_SETTINGS_B64";
pub const DEFAULT_CONFIG: &str = "infra/env/config.yaml";
pub const DEFAULT_ENV: &str = ".env";
#[derive(Clone, Serialize, Deserialize)]
#[serde(transparent)]
pub struct SecretToken(String);
impl SecretToken {
    pub fn expose(&self) -> &str {
        &self.0
    }
}
impl fmt::Debug for SecretToken {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("SecretToken(********)")
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ApiSettings {
    pub host: String,
    pub port: u16,
    pub auth_token: SecretToken,
    pub shutdown_timeout_seconds: u64,
}
impl ApiSettings {
    pub fn socket_addr(&self) -> Result<SocketAddr> {
        self.host
            .parse()
            .map(|host| SocketAddr::new(host, self.port))
            .map_err(|error| {
                CoreError::caused_by(ErrorCode::Configuration, "Некорректный адрес API", error)
            })
    }
}
#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub enum LogLevel {
    DEBUG,
    INFO,
    WARNING,
    ERROR,
    CRITICAL,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LoggingSettings {
    pub level: LogLevel,
}
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Provider {
    #[default]
    #[serde(rename = "whisper.cpp")]
    WhisperCpp,
    #[serde(rename = "gigaam")]
    GigaAm,
}
impl Provider {
    pub fn id(self) -> &'static str {
        match self {
            Self::WhisperCpp => "whisper.cpp",
            Self::GigaAm => "gigaam",
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EngineSettings {
    #[serde(default)]
    pub provider: Provider,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub executable: Option<PathBuf>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model_path: Option<PathBuf>,
    #[serde(default = "default_gigaam_model_id")]
    pub model_id: String,
    #[serde(default = "default_threads")]
    pub threads: usize,
    #[serde(default = "default_startup_timeout_seconds")]
    pub startup_timeout_seconds: f64,
    #[serde(default = "default_request_timeout_seconds")]
    pub request_timeout_seconds: f64,
    #[serde(default = "default_shutdown_timeout_seconds")]
    pub shutdown_timeout_seconds: f64,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct RecordingLimits {
    pub max_bytes: u64,
    pub max_duration_seconds: f64,
    pub chunk_seconds: f64,
    pub timeout_seconds: f64,
}
impl Default for RecordingLimits {
    fn default() -> Self {
        Self {
            max_bytes: 1024 * 1024 * 1024,
            max_duration_seconds: 7200.,
            chunk_seconds: 10.,
            timeout_seconds: 3600.,
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecordingSettings {
    #[serde(flatten)]
    pub engine: EngineSettings,
    #[serde(default = "default_window_bytes")]
    pub max_audio_bytes: u64,
    #[serde(default = "default_max_duration_seconds")]
    pub max_duration_seconds: f64,
    #[serde(default)]
    pub recording: RecordingLimits,
    #[serde(default)]
    pub diarization: DiarizationSettings,
}
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiarizationSettings {
    pub segmentation_model: Option<std::path::PathBuf>,
    pub embedding_model: Option<std::path::PathBuf>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StreamingSettings {
    #[serde(flatten)]
    pub engine: EngineSettings,
    #[serde(default = "default_partial_interval_seconds")]
    pub partial_interval_seconds: f64,
    #[serde(default = "default_window_seconds")]
    pub window_seconds: f64,
    #[serde(default = "default_silence_seconds")]
    pub silence_seconds: f64,
    #[serde(default = "default_silence_threshold")]
    pub silence_threshold: f64,
    #[serde(default = "default_chunk_seconds")]
    pub max_chunk_seconds: f64,
    #[serde(default = "default_queue_capacity")]
    pub queue_capacity: usize,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    pub schema_version: u32,
    pub api: ApiSettings,
    pub logging: LoggingSettings,
    #[serde(default)]
    pub stt: Option<RecordingSettings>,
    #[serde(default)]
    pub stt_streaming: Option<StreamingSettings>,
}
fn default_gigaam_model_id() -> String {
    "gigaam-v3-e2e-rnnt".into()
}
fn default_threads() -> usize {
    4
}
fn default_startup_timeout_seconds() -> f64 {
    60.
}
fn default_max_duration_seconds() -> f64 {
    60.
}
fn default_request_timeout_seconds() -> f64 {
    120.
}
fn default_shutdown_timeout_seconds() -> f64 {
    5.
}
fn default_partial_interval_seconds() -> f64 {
    1.
}
fn default_window_seconds() -> f64 {
    15.
}
fn default_window_bytes() -> u64 {
    4 * 1024 * 1024
}
fn default_silence_seconds() -> f64 {
    0.7
}
fn default_silence_threshold() -> f64 {
    0.005
}
fn default_chunk_seconds() -> f64 {
    0.25
}
fn default_queue_capacity() -> usize {
    128
}
fn invalid_settings() -> CoreError {
    CoreError::new(
        ErrorCode::Configuration,
        "Некорректные поля, типы или диапазоны настроек; значения скрыты",
    )
}
fn validate_range(value: f64, min: f64, max: f64) -> Result<()> {
    if value.is_finite() && value >= min && value <= max {
        Ok(())
    } else {
        Err(invalid_settings())
    }
}
fn validate_positive(value: f64, max: f64) -> Result<()> {
    if value.is_finite() && value > 0. && value <= max {
        Ok(())
    } else {
        Err(invalid_settings())
    }
}
fn normalize_absolute_path(path: &mut PathBuf) -> Result<()> {
    let text = path.to_string_lossy();
    if text == "~" || text.starts_with("~/") {
        let home = std::env::var_os("HOME")
            .or_else(|| std::env::var_os("USERPROFILE"))
            .ok_or_else(invalid_settings)?;
        *path = PathBuf::from(home).join(text.strip_prefix("~/").unwrap_or(""));
    }
    if path.is_absolute() {
        Ok(())
    } else {
        Err(invalid_settings())
    }
}
impl EngineSettings {
    fn validate(&mut self) -> Result<()> {
        if let Some(path) = &mut self.model_path {
            normalize_absolute_path(path)?;
        }
        if self.threads == 0
            || self.threads > 16
            || self.model_id.trim().is_empty()
            || self.model_id != self.model_id.trim()
        {
            return Err(invalid_settings());
        }
        validate_positive(self.startup_timeout_seconds, 300.)?;
        validate_positive(self.request_timeout_seconds, 600.)?;
        validate_positive(self.shutdown_timeout_seconds, 30.)?;
        match self.provider {
            Provider::WhisperCpp => {
                if self.model_path.is_none() {
                    return Err(invalid_settings());
                }
                normalize_absolute_path(self.executable.as_mut().ok_or_else(invalid_settings)?)?
            }
            Provider::GigaAm => {
                if self.executable.is_some() || self.model_id != default_gigaam_model_id() {
                    return Err(invalid_settings());
                }
            }
        }
        Ok(())
    }
}
const ENGINE_KEYS: &[&str] = &[
    "provider",
    "executable",
    "model_path",
    "model_id",
    "threads",
    "startup_timeout_seconds",
    "request_timeout_seconds",
    "shutdown_timeout_seconds",
];
fn validate_engine_keys(value: &Value, extra: &[&str]) -> Result<()> {
    if let Some(fields) = value.as_object()
        && fields
            .keys()
            .any(|k| !ENGINE_KEYS.contains(&k.as_str()) && !extra.contains(&k.as_str()))
    {
        return Err(invalid_settings());
    }
    Ok(())
}
impl Settings {
    pub fn from_value(mut payload: Value) -> Result<Self> {
        for section in ["stt", "stt_streaming"] {
            if let Some(fields) = payload.get_mut(section).and_then(Value::as_object_mut) {
                if !fields.contains_key("provider") {
                    let provider = if fields.contains_key("executable") {
                        "whisper.cpp"
                    } else {
                        "gigaam"
                    };
                    fields.insert("provider".into(), Value::String(provider.into()));
                }
                if fields.get("provider").and_then(Value::as_str) == Some("whisper.cpp")
                    && !fields.contains_key("model_id")
                {
                    return Err(invalid_settings());
                }
            }
        }
        if let Some(v) = payload.get("stt") {
            validate_engine_keys(
                v,
                &[
                    "max_audio_bytes",
                    "max_duration_seconds",
                    "recording",
                    "diarization",
                ],
            )?;
        }
        if let Some(v) = payload.get("stt_streaming") {
            validate_engine_keys(
                v,
                &[
                    "partial_interval_seconds",
                    "window_seconds",
                    "silence_seconds",
                    "silence_threshold",
                    "max_chunk_seconds",
                    "queue_capacity",
                ],
            )?;
        }
        let mut settings: Self = serde_json::from_value(payload).map_err(|e| {
            CoreError::caused_by(ErrorCode::Configuration, invalid_settings().message, e)
        })?;
        if settings.schema_version != 1 {
            return Err(invalid_settings());
        }
        settings.api.validate()?;
        if let Some(recording) = &mut settings.stt {
            recording.validate()?;
        }
        if let Some(streaming) = &mut settings.stt_streaming {
            streaming.validate()?;
        }
        Ok(settings)
    }
}
impl ApiSettings {
    fn validate(&self) -> Result<()> {
        if !["127.0.0.1", "::1"].contains(&self.host.as_str())
            || self.port == 0
            || !(1..=120).contains(&self.shutdown_timeout_seconds)
        {
            return Err(invalid_settings());
        }
        let token = self.auth_token.expose();
        if token.len() < 32
            || !token
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'_')
        {
            return Err(invalid_settings());
        }
        Ok(())
    }
}
impl RecordingSettings {
    fn validate(&mut self) -> Result<()> {
        self.engine.validate()?;
        if self.diarization.segmentation_model.is_some()
            != self.diarization.embedding_model.is_some()
        {
            return Err(invalid_settings());
        }
        for path in [
            &mut self.diarization.segmentation_model,
            &mut self.diarization.embedding_model,
        ]
        .into_iter()
        .flatten()
        {
            normalize_absolute_path(path)?;
        }
        if self.max_audio_bytes == 0
            || self.max_audio_bytes > 32 * 1024 * 1024
            || self.recording.max_bytes == 0
            || self.recording.max_bytes > 4 * 1024 * 1024 * 1024
        {
            return Err(invalid_settings());
        }
        validate_positive(self.max_duration_seconds, 300.)?;
        validate_positive(self.recording.max_duration_seconds, 24. * 3600.)?;
        validate_positive(self.recording.timeout_seconds, 24. * 3600.)?;
        validate_range(self.recording.chunk_seconds, 1., 60.)?;
        Ok(())
    }
}
impl StreamingSettings {
    fn validate(&mut self) -> Result<()> {
        self.engine.validate()?;
        validate_range(self.partial_interval_seconds, 0.2, 5.)?;
        validate_range(self.window_seconds, 2., 30.)?;
        validate_range(self.silence_seconds, 0.2, 3.)?;
        validate_range(self.silence_threshold, 0., 0.1)?;
        validate_range(self.max_chunk_seconds, 0.02, 1.)?;
        if self.queue_capacity == 0
            || self.queue_capacity > 256
            || self.partial_interval_seconds.max(self.silence_seconds) > self.window_seconds
        {
            return Err(invalid_settings());
        }
        Ok(())
    }
}
#[derive(Default)]
struct AliasGuard {
    aliases: bool,
    depth: usize,
    excessive_depth: bool,
}
impl EventReceiver for AliasGuard {
    fn on_event(&mut self, event: Event) {
        self.aliases |= matches!(event, Event::Alias(_));
        match event {
            Event::SequenceStart(..) | Event::MappingStart(..) => {
                self.depth += 1;
                self.excessive_depth |= self.depth > 64;
            }
            Event::SequenceEnd | Event::MappingEnd => self.depth = self.depth.saturating_sub(1),
            _ => {}
        }
    }
}
fn validate_yaml(value: &serde_yaml_ng::Value) -> Result<()> {
    match value {
        serde_yaml_ng::Value::Mapping(map) => {
            for (key, value) in map {
                let key = key.as_str().ok_or_else(invalid_settings)?;
                if key == "<<" {
                    return Err(invalid_settings());
                }
                validate_yaml(value)?;
            }
        }
        serde_yaml_ng::Value::Sequence(items) => {
            for item in items {
                validate_yaml(item)?;
            }
        }
        serde_yaml_ng::Value::Tagged(_) => return Err(invalid_settings()),
        _ => {}
    }
    Ok(())
}
pub fn parse_configuration(content: &str) -> Result<Settings> {
    let mut guard = AliasGuard::default();
    Parser::new_from_str(content)
        .load(&mut guard, true)
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Некорректный YAML; значения скрыты",
                e,
            )
        })?;
    if guard.excessive_depth {
        return Err(invalid_settings());
    }
    if guard.aliases {
        return Err(CoreError::new(
            ErrorCode::Configuration,
            "YAML aliases запрещены",
        ));
    }
    let yaml: serde_yaml_ng::Value = serde_yaml_ng::from_str(content).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Некорректный YAML; значения скрыты",
            e,
        )
    })?;
    validate_yaml(&yaml)?;
    Settings::from_value(serde_json::to_value(yaml).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, invalid_settings().message, e)
    })?)
}
pub fn load_configuration(path: &Path) -> Result<Settings> {
    let content = fs::read_to_string(path).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось прочитать файл конфигурации",
            e,
        )
    })?;
    parse_configuration(&content)
}
fn prepare_runtime_directory(path: &Path) -> Result<PathBuf> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    fs::create_dir_all(parent).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось создать каталог runtime",
            e,
        )
    })?;
    fs::canonicalize(parent).map_err(|error| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось определить каталог runtime",
            error,
        )
    })
}

pub fn write_private_file(path: &Path, content: &[u8]) -> Result<()> {
    let parent = prepare_runtime_directory(path)?;
    let mut file = tempfile::NamedTempFile::new_in(parent).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось создать runtime-файл",
            e,
        )
    })?;
    file.write_all(content)
        .and_then(|_| file.as_file().sync_all())
        .map_err(|e| {
            CoreError::caused_by(
                ErrorCode::Configuration,
                "Не удалось записать runtime-файл",
                e,
            )
        })?;
    file.persist(path).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось заменить runtime-файл",
            e,
        )
    })?;
    Ok(())
}
pub fn export_environment(config: &Path, output: &Path) -> Result<()> {
    let input = fs::canonicalize(config).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось прочитать файл конфигурации",
            e,
        )
    })?;
    let settings = load_configuration(config)?;
    // Разрешаем родительский каталог после создания: путь с отсутствующим
    // промежуточным каталогом и `..` тоже может указывать на исходный YAML.
    let target =
        prepare_runtime_directory(output)?.join(output.file_name().ok_or_else(invalid_settings)?);
    if input == target || fs::canonicalize(output).is_ok_and(|path| path == input) {
        return Err(CoreError::new(
            ErrorCode::Configuration,
            "Выходной ENV-файл не должен заменять исходный YAML",
        ));
    }
    let json = serde_json::to_vec(&settings).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, invalid_settings().message, e)
    })?;
    write_private_file(
        output,
        format!("{RUNTIME_ENV_KEY}={}\n", STANDARD.encode(json)).as_bytes(),
    )
}
pub fn load_environment(path: &Path) -> Result<Settings> {
    let content = fs::read_to_string(path).map_err(|e| {
        CoreError::caused_by(
            ErrorCode::Configuration,
            "Не удалось прочитать runtime-файл",
            e,
        )
    })?;
    let mut lines = content.lines();
    let encoded = lines
        .next()
        .and_then(|l| l.strip_prefix(&format!("{RUNTIME_ENV_KEY}=")))
        .ok_or_else(invalid_settings)?;
    if lines.next().is_some() {
        return Err(invalid_settings());
    }
    let data = STANDARD.decode(encoded).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, "Некорректный runtime-файл", e)
    })?;
    let value = serde_json::from_slice(&data).map_err(|e| {
        CoreError::caused_by(ErrorCode::Configuration, "Некорректный runtime-файл", e)
    })?;
    Settings::from_value(value)
}
