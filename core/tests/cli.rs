mod common;
use serde_json::json;
use std::{
    io::{Read, Write},
    process::{Command, Stdio},
    time::Duration,
};
const BINARY: &str = env!("CARGO_BIN_EXE_veles-core");
fn config(dir: &std::path::Path, mode: &str) -> std::path::PathBuf {
    let model = dir.join("model");
    std::fs::write(&model, mode).unwrap();
    let mut p = common::payload();
    p["stt"] = serde_json::to_value(common::whisper_settings(&model)).unwrap();
    p["stt_streaming"] = p["stt"].clone();
    p["stt"]["diarization"] = json!({"segmentation_model":model,"embedding_model":model});
    let path = dir.join("config.yaml");
    std::fs::write(&path, serde_json::to_string(&p).unwrap()).unwrap();
    path
}
#[test]
fn version_works_outside_repository() {
    let dir = tempfile::tempdir().unwrap();
    let result = Command::new(BINARY)
        .arg("--version")
        .current_dir(dir.path())
        .output()
        .unwrap();
    assert!(result.status.success());
    assert_eq!(result.stdout, b"0.1.0\n");
    assert!(result.stderr.is_empty());
}
#[test]
fn config_check_creates_no_files_and_hides_secrets() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.yaml");
    std::fs::write(&path, serde_json::to_string(&common::payload()).unwrap()).unwrap();
    let result = Command::new(BINARY)
        .args(["config-check", "--config"])
        .arg(&path)
        .current_dir(dir.path())
        .output()
        .unwrap();
    assert!(result.status.success());
    assert!(!dir.path().join(".env").exists());
    let mut p = common::payload();
    p["api"]["port"] = json!(0);
    std::fs::write(&path, serde_json::to_string(&p).unwrap()).unwrap();
    let result = Command::new(BINARY)
        .args(["config-check", "--config"])
        .arg(path)
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(1));
    let error = String::from_utf8_lossy(&result.stderr);
    assert!(
        !error.contains(common::TOKEN) && !error.contains("panicked") && !error.contains("source:")
    );
}
#[test]
fn export_uses_explicit_paths_and_env_round_trip() {
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config.yaml");
    let snapshot = dir.path().join("settings.env");
    std::fs::write(&config, serde_json::to_string(&common::payload()).unwrap()).unwrap();
    let result = Command::new(BINARY)
        .args(["env", "--config"])
        .arg(&config)
        .arg("--output")
        .arg(&snapshot)
        .output()
        .unwrap();
    assert!(result.status.success());
    let settings = veles_core::core::configuration::load_environment(&snapshot).unwrap();
    assert_eq!(settings.api.port, 8765);
}
#[test]
fn serve_rejects_ambiguous_source() {
    let result = Command::new(BINARY)
        .args(["serve", "--config", "a", "--env-file", "b"])
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(2));
}
#[test]
fn recording_cli_works_outside_repository() {
    let dir = tempfile::tempdir().unwrap();
    let path = config(dir.path(), "timestamps");
    let audio = dir.path().join("audio.wav");
    std::fs::write(
        &audio,
        veles_core::speech::audio::pcm_to_wav(&common::voice(0.1))
            .unwrap()
            .content,
    )
    .unwrap();
    let result = Command::new(BINARY)
        .env("SHERPA_ONNX_DYLIB_PATH", common::fake_diarization_library())
        .arg("transcribe")
        .arg(&audio)
        .args(["--config"])
        .arg(&path)
        .args(["--output-format", "json"])
        .current_dir(dir.path())
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let output: serde_json::Value = serde_json::from_slice(&result.stdout).unwrap();
    assert_eq!(output["text"], "Распознанный текст");
    assert_eq!(output["segments"][0]["timing"], "chunk");
    assert_eq!(output["segments"][0]["attribution"]["speaker_id"], 1);
}
#[test]
fn cli_passes_languages_and_environment_snapshot() {
    let dir = tempfile::tempdir().unwrap();
    let path = config(dir.path(), "normal");
    let audio = dir.path().join("audio.wav");
    std::fs::write(
        &audio,
        veles_core::speech::audio::pcm_to_wav(&common::voice(0.1))
            .unwrap()
            .content,
    )
    .unwrap();
    let snapshot = dir.path().join("settings.env");
    veles_core::core::configuration::export_environment(&path, &snapshot).unwrap();
    for language in ["ru", "en", "auto"] {
        let result = Command::new(BINARY)
            .env("SHERPA_ONNX_DYLIB_PATH", common::fake_diarization_library())
            .arg("transcribe")
            .arg(&audio)
            .arg("--env-file")
            .arg(&snapshot)
            .args(["--language", language])
            .current_dir(dir.path())
            .output()
            .unwrap();
        assert!(result.status.success());
        assert_eq!(
            String::from_utf8(result.stdout).unwrap(),
            "Распознанный текст\n"
        );
    }
    assert_eq!(
        common::engine_events(&dir.path().join("model"))
            .iter()
            .filter(|e| e.starts_with("request:"))
            .cloned()
            .collect::<Vec<_>>(),
        vec!["request:ru", "request:en", "request:auto"]
    );
}
#[test]
fn bad_audio_and_silence_do_not_start_engine() {
    let dir = tempfile::tempdir().unwrap();
    let path = config(dir.path(), "normal");
    let audio = dir.path().join("audio.wav");
    for (valid, code) in [(false, 1), (true, 0)] {
        std::fs::write(
            &audio,
            if valid {
                veles_core::speech::audio::pcm_to_wav(&vec![0; 3200])
                    .unwrap()
                    .content
            } else {
                vec![1, 2, 3]
            },
        )
        .unwrap();
        let result = Command::new(BINARY)
            .env("SHERPA_ONNX_DYLIB_PATH", common::fake_diarization_library())
            .arg("transcribe")
            .arg(&audio)
            .arg("--config")
            .arg(&path)
            .output()
            .unwrap();
        assert_eq!(result.status.code(), Some(code));
        assert!(common::engine_events(&dir.path().join("model")).is_empty());
    }
}
#[test]
fn cli_requires_enabled_mode() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("config.yaml");
    std::fs::write(&path, serde_json::to_string(&common::payload()).unwrap()).unwrap();
    for mode in ["transcribe", "stream-transcribe"] {
        let mut command = Command::new(BINARY);
        command.arg(mode);
        if mode == "transcribe" {
            command.arg("missing.wav");
        }
        let result = command.arg("--config").arg(&path).output().unwrap();
        assert_eq!(result.status.code(), Some(1));
    }
}
#[cfg(unix)]
#[test]
fn streaming_pipe_emits_ndjson() {
    let dir = tempfile::tempdir().unwrap();
    let path = config(dir.path(), "normal");
    let mut child = Command::new(BINARY)
        .args(["stream-transcribe", "--config"])
        .arg(&path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let input = child.stdin.take().unwrap();
    let writer = std::thread::spawn(move || {
        let mut input = input;
        input.write_all(&common::voice(1.)).unwrap();
    });
    let result = child.wait_with_output().unwrap();
    writer.join().unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let events: Vec<serde_json::Value> = String::from_utf8(result.stdout)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(events[0]["kind"], "started");
    assert_eq!(events.last().unwrap()["kind"], "ended");
    assert!(events.iter().any(|e| e["kind"] == "final"));
}
#[cfg(unix)]
#[test]
fn cancelling_idle_pipe_does_not_wait_for_eof() {
    let dir = tempfile::tempdir().unwrap();
    let path = config(dir.path(), "normal");
    let mut child = Command::new(BINARY)
        .args(["stream-transcribe", "--config"])
        .arg(path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let mut output = child.stdout.take().unwrap();
    let mut first = Vec::new();
    loop {
        let mut byte = [0];
        output.read_exact(&mut byte).unwrap();
        first.push(byte[0]);
        if byte[0] == b'\n' {
            break;
        }
    }
    assert_eq!(
        serde_json::from_slice::<serde_json::Value>(&first).unwrap()["kind"],
        "started"
    );
    unsafe {
        libc::kill(child.id() as i32, libc::SIGINT);
    }
    let deadline = std::time::Instant::now() + Duration::from_secs(3);
    loop {
        if let Some(status) = child.try_wait().unwrap() {
            assert_eq!(status.code(), Some(130));
            break;
        }
        if std::time::Instant::now() > deadline {
            child.kill().unwrap();
            child.wait().unwrap();
            panic!("stdin prevented cancellation");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}
#[cfg(unix)]
#[test]
fn service_process_health_and_signal_shutdown() {
    let dir = tempfile::tempdir().unwrap();
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    drop(listener);
    let mut payload = common::payload();
    payload["api"]["port"] = json!(port);
    let path = dir.path().join("config.yaml");
    std::fs::write(&path, serde_json::to_string(&payload).unwrap()).unwrap();
    let mut child = Command::new(BINARY)
        .args(["serve", "--config"])
        .arg(&path)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    loop {
        let check = Command::new(BINARY)
            .args(["health-check", "--config"])
            .arg(&path)
            .output()
            .unwrap();
        if check.status.success() {
            break;
        }
        if std::time::Instant::now() > deadline {
            child.kill().unwrap();
            panic!("API did not start");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    unsafe {
        libc::kill(child.id() as i32, libc::SIGTERM);
    }
    wait_for_exit(&mut child);
    assert!(child.wait().unwrap().success());
}

#[cfg(unix)]
fn wait_for_exit(child: &mut std::process::Child) {
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    while child.try_wait().unwrap().is_none() {
        if std::time::Instant::now() > deadline {
            child.kill().unwrap();
            panic!("service did not stop");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}
#[test]
fn license_report_requires_text_and_excludes_development_dependencies() {
    let directory = tempfile::tempdir().unwrap();
    let manifest = directory.path().join("Cargo.toml");
    std::fs::write(&manifest, "").unwrap();
    let package = |id: &str| json!({"id":id,"name":id,"version":"1","license":"MIT","license_file":null,"manifest_path":manifest});
    let metadata = json!({"packages":[package("core"),package("dev")],"resolve":{"root":"core","nodes":[{"id":"core","deps":[{"pkg":"dev","dep_kinds":[{"kind":"dev"}]}]}]}});
    let report = || {
        let mut child = Command::new(BINARY)
            .arg("license-report")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        child
            .stdin
            .take()
            .unwrap()
            .write_all(metadata.to_string().as_bytes())
            .unwrap();
        child.wait_with_output().unwrap()
    };
    assert!(!report().status.success());
    std::fs::write(directory.path().join("MIT-LICENSE"), "License text").unwrap();
    let result = report();
    assert!(result.status.success());
    let text = String::from_utf8(result.stdout).unwrap();
    assert!(text.contains("License text"));
    assert!(!text.contains("## dev"));
}
#[cfg(unix)]
#[test]
fn non_utf8_audio_path_returns_error_without_panic() {
    use std::os::unix::ffi::OsStringExt;
    let directory = tempfile::tempdir().unwrap();
    let config = config(directory.path(), "normal");
    let path = directory.path().join(std::ffi::OsString::from_vec(vec![
        b'a', 0xff, b'.', b'w', b'a', b'v',
    ]));
    let result = Command::new(BINARY)
        .env("SHERPA_ONNX_DYLIB_PATH", common::fake_diarization_library())
        .arg("transcribe")
        .arg(path)
        .arg("--config")
        .arg(config)
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(1));
    assert!(!String::from_utf8_lossy(&result.stderr).contains("panicked"));
}

#[cfg(unix)]
#[test]
fn diarization_worker_stops_on_cancellation_and_abrupt_parent_exit() {
    for signal in [libc::SIGTERM, libc::SIGKILL] {
        let dir = tempfile::tempdir().unwrap();
        let configuration = config(dir.path(), "normal");
        let audio = dir.path().join("audio.wav");
        let pid_file = dir.path().join("diarizer.pid");
        std::fs::write(
            &audio,
            veles_core::speech::audio::pcm_to_wav(&common::voice(0.1))
                .unwrap()
                .content,
        )
        .unwrap();
        let mut child = Command::new(BINARY)
            .arg("transcribe")
            .arg(audio)
            .arg("--config")
            .arg(configuration)
            .env("SHERPA_ONNX_DYLIB_PATH", common::fake_diarization_library())
            .env("VELES_TEST_DIARIZER_PID", &pid_file)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let deadline = std::time::Instant::now() + Duration::from_secs(5);
        while !pid_file.exists() {
            if std::time::Instant::now() > deadline {
                child.kill().unwrap();
                child.wait().unwrap();
                panic!("diarization worker did not start");
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let worker: i32 = std::fs::read_to_string(pid_file).unwrap().parse().unwrap();
        unsafe {
            libc::kill(child.id() as i32, signal);
        }
        wait_for_exit(&mut child);
        let deadline = std::time::Instant::now() + Duration::from_secs(5);
        while unsafe { libc::kill(worker, 0) } == 0 {
            if std::time::Instant::now() > deadline {
                unsafe {
                    libc::kill(worker, libc::SIGKILL);
                }
                panic!("orphan diarization worker");
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        if signal == libc::SIGTERM {
            assert_eq!(child.wait().unwrap().code(), Some(130));
        }
    }
}

#[test]
fn check_models_reports_required_without_creating_cache_or_using_a_config() {
    let dir = tempfile::tempdir().unwrap();
    let cache = dir.path().join("models");
    let progress = dir.path().join("progress.json");
    let result = Command::new(BINARY)
        .args(["check-models", "--progress-path"])
        .arg(&progress)
        .env("VELES_MODELS_DIR", &cache)
        .current_dir(dir.path())
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let state: serde_json::Value = serde_json::from_slice(&result.stdout).unwrap();
    assert_eq!(state["phase"], "required");
    let catalog = state["models"].as_array().unwrap();
    assert_eq!(catalog.len(), 3);
    assert_eq!(
        catalog
            .iter()
            .map(|model| model["bytes"].as_u64().unwrap())
            .sum::<u64>(),
        state["total_bytes"].as_u64().unwrap()
    );
    assert!(catalog.iter().all(|model| {
        model["source_url"]
            .as_str()
            .unwrap()
            .starts_with("https://")
    }));
    assert_eq!(state["completed_bytes"], 0);
    assert!(state["total_bytes"].as_u64().unwrap() > 900_000_000);
    assert_eq!(
        serde_json::from_slice::<serde_json::Value>(&std::fs::read(progress).unwrap()).unwrap(),
        state
    );
    assert!(!cache.exists());
}

#[test]
fn model_failure_stdout_has_only_a_safe_code_and_a_matching_exit_status() {
    let dir = tempfile::tempdir().unwrap();
    let cache = dir.path().join("not-a-directory");
    std::fs::write(&cache, b"occupied").unwrap();
    let result = Command::new(BINARY)
        .args(["prepare-models", "--output-format", "json"])
        .env("VELES_MODELS_DIR", &cache)
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(29));
    assert_eq!(
        serde_json::from_slice::<serde_json::Value>(&result.stdout).unwrap(),
        json!({"error":"unknown"})
    );
}
