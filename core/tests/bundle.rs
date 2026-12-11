#![cfg(target_os = "macos")]
mod common;
use std::{
    path::{Path, PathBuf},
    process::Command,
};
fn executable() -> PathBuf {
    std::env::var_os("VELES_CORE_BUNDLE")
        .map(PathBuf::from)
        .expect("VELES_CORE_BUNDLE is required")
}
fn files(root: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for entry in std::fs::read_dir(root).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            found.extend(files(&path));
        } else {
            found.push(path);
        }
    }
    found
}
#[test]
#[ignore = "требуется готовый macOS helper в VELES_CORE_BUNDLE"]
fn standalone_bundle_has_no_python_weights_or_checkout_dependency() {
    let binary = executable();
    let root = binary.parent().unwrap().parent().unwrap().parent().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let result = Command::new(&binary)
        .arg("--version")
        .current_dir(dir.path())
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HOME", dir.path())
        .output()
        .unwrap();
    assert!(result.status.success());
    assert_eq!(result.stdout, b"0.1.0\n");
    for path in files(root) {
        let name = path.file_name().unwrap().to_string_lossy().to_lowercase();
        assert!(
            !name.contains("python")
                && !name.ends_with(".pyc")
                && !name.ends_with(".py")
                && name != "direct_url.json",
            "{}",
            path.display()
        );
        if matches!(
            path.extension().and_then(|s| s.to_str()),
            Some("onnx" | "gguf" | "safetensors" | "bin" | "pt")
        ) {
            assert_eq!(
                path.strip_prefix(root).unwrap(),
                Path::new("Contents/Resources/gigaam_v3.onnx")
            );
        }
    }
    let verified = Command::new("shasum")
        .args([
            "-a",
            "256",
            "-c",
            "Contents/Resources/runtime-assets.sha256",
        ])
        .current_dir(root)
        .output()
        .unwrap();
    assert!(verified.status.success());
}
#[test]
#[ignore = "требуется helper, кеш модели и VELES_STT_TEST_AUDIO"]
fn standalone_bundle_recognizes_with_managed_weights() {
    let binary = executable();
    let dir = tempfile::tempdir().unwrap();
    let home = std::env::var_os("HOME").expect("HOME is required for the managed model cache");
    let audio = std::env::var("VELES_STT_TEST_AUDIO").unwrap();
    let mut settings = common::payload();
    settings["stt"] = serde_json::json!({"provider":"gigaam"});
    let config = dir.path().join("config.yaml");
    std::fs::write(&config, settings.to_string()).unwrap();
    let result = Command::new(&binary)
        .arg("transcribe")
        .arg(audio)
        .args(["--config"])
        .arg(config)
        .args(["--output-format", "json"])
        .current_dir(dir.path())
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HOME", home)
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let transcript: veles_core::speech::recording_workflow::contracts::DiarizedTranscript =
        serde_json::from_slice(&result.stdout).unwrap();
    assert!(!transcript.text.is_empty());
    assert!(!transcript.segments.is_empty());
}

#[test]
#[ignore = "требуется helper и внешний кеш GigaAM"]
fn standalone_gigaam_worker_accepts_audio_shorter_than_its_stft_window() {
    use std::{io::Write, process::Stdio};
    let manifest = veles_core::speech::adapters::gigaam::assets::manifest().unwrap();
    let models = veles_core::core::paths::model_cache_directory()
        .unwrap()
        .join(manifest.id)
        .join(manifest.revision);
    let mut child = Command::new(executable())
        .args(["gigaam-worker", "--model-path"])
        .arg(models)
        .args(["--threads", "2"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    {
        let mut input = child.stdin.take().unwrap();
        for pcm in [vec![1, 0], [1, 0].repeat(80)] {
            let wav = veles_core::speech::audio::pcm_to_wav(&pcm).unwrap();
            input
                .write_all(&(wav.content.len() as u32).to_be_bytes())
                .unwrap();
            input.write_all(&wav.content).unwrap();
        }
    }
    let output = child.wait_with_output().unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let response = String::from_utf8(output.stdout).unwrap();
    let lines: Vec<_> = response.lines().collect();
    assert_eq!(lines.len(), 3);
    assert_eq!(lines[0], "ready");
    for line in &lines[1..] {
        serde_json::from_str::<String>(line).unwrap();
    }
}
