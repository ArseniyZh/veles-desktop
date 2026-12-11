mod common;
use common::{TOKEN, engine, payload};
use serde_json::json;
use std::fs;
use veles_core::core::configuration::{
    Settings, export_environment, load_configuration, load_environment, parse_configuration,
};
#[test]
fn defaults_disable_both_modes() {
    let s = Settings::from_value(payload()).unwrap();
    assert!(s.stt.is_none() && s.stt_streaming.is_none());
}
#[test]
fn settings_debug_hides_token() {
    assert!(!format!("{:?}", Settings::from_value(payload()).unwrap()).contains(TOKEN));
}
#[test]
fn both_modes_round_trip_through_private_env() {
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("settings.yaml");
    let output = dir.path().join("settings.env");
    let mut p = payload();
    p["stt"] = engine();
    p["stt_streaming"] = engine();
    fs::write(&config, serde_json::to_string(&p).unwrap()).unwrap();
    export_environment(&config, &output).unwrap();
    let s = load_environment(&output).unwrap();
    assert_eq!(s.stt.unwrap().engine.model_id, "gigaam-v3-e2e-rnnt");
    assert!(s.stt_streaming.is_some());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            fs::metadata(&output).unwrap().permissions().mode() & 0o777,
            0o600
        );
    }
}
#[test]
fn export_does_not_overwrite_source() {
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("config");
    let content = serde_json::to_string(&payload()).unwrap();
    fs::write(&p, &content).unwrap();
    assert!(export_environment(&p, &p).is_err());
    assert_eq!(fs::read_to_string(&p).unwrap(), content);
}

#[test]
fn export_does_not_overwrite_source_through_a_missing_parent() {
    let directory = tempfile::tempdir().unwrap();
    let config = directory.path().join("settings.yaml");
    let content = serde_json::to_string(&payload()).unwrap();
    fs::write(&config, &content).unwrap();
    let alias = directory.path().join("new-directory/../settings.yaml");
    assert!(export_environment(&config, &alias).is_err());
    assert_eq!(fs::read_to_string(&config).unwrap(), content);
}
#[test]
fn invalid_export_preserves_snapshot() {
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("config");
    let out = dir.path().join("env");
    fs::write(&p, "broken").unwrap();
    fs::write(&out, "previous").unwrap();
    assert!(export_environment(&p, &out).is_err());
    assert_eq!(fs::read_to_string(out).unwrap(), "previous");
}
#[test]
fn failed_replace_preserves_destination() {
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("config");
    fs::write(&p, serde_json::to_string(&payload()).unwrap()).unwrap();
    let out = dir.path().join("directory");
    fs::create_dir(&out).unwrap();
    assert!(export_environment(&p, &out).is_err());
    assert!(out.is_dir());
}
#[test]
fn corrupt_env_is_rejected() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("env");
    for content in [
        "",
        "OTHER=abc",
        "VELES_CORE_SETTINGS_B64=***",
        "VELES_CORE_SETTINGS_B64=e30=\nEXTRA=x",
        "VELES_CORE_SETTINGS_B64=eyJzY2hlbWFfdmVyc2lvbiI6Mn0=",
    ] {
        fs::write(&path, content).unwrap();
        assert!(load_environment(&path).is_err(), "{content}");
    }
}
#[test]
fn missing_yaml_is_reported() {
    assert!(
        load_configuration(&std::env::temp_dir().join("veles-nonexistent-settings.yaml")).is_err()
    );
}
#[test]
fn aliases_duplicate_and_non_string_keys_are_rejected() {
    for yaml in [
        "",
        "{a: 1, a: 2}",
        "a: &x [1]\nb: *x",
        "a: {<<: {b: 2}}",
        "true: x",
        "a: !!binary dG9rZW4=",
        "a: [",
    ] {
        assert!(parse_configuration(yaml).is_err(), "{yaml}");
    }
}
#[test]
fn invalid_root_settings_are_rejected() {
    for (key, value) in [
        ("schema_version", json!(0)),
        ("schema_version", json!(2)),
        ("schema_version", json!("1")),
        ("unknown", json!(1)),
    ] {
        let mut p = payload();
        p[key] = value;
        assert!(Settings::from_value(p).is_err());
    }
}
#[test]
fn invalid_api_settings_are_rejected() {
    for (key, value) in [
        ("host", json!("0.0.0.0")),
        ("host", json!("localhost")),
        ("port", json!(0)),
        ("port", json!(65536)),
        ("port", json!("8765")),
        ("port", json!(true)),
        ("auth_token", json!("short")),
        (
            "auth_token",
            json!("secret secret secret secret secret secret"),
        ),
        (
            "auth_token",
            json!("токен-токен-токен-токен-токен-токен-токен"),
        ),
        ("shutdown_timeout_seconds", json!(0)),
        ("shutdown_timeout_seconds", json!(121)),
        ("unknown", json!(1)),
    ] {
        let mut p = payload();
        p["api"][key] = value;
        let e = Settings::from_value(p).unwrap_err();
        assert!(!e.to_string().contains("secret secret"));
    }
}
#[test]
fn invalid_engine_settings_are_rejected() {
    for (key, value) in [
        ("model_path", json!("relative")),
        ("model_path", json!(123)),
        ("model_path", json!("~missing-veles-user/weights")),
        ("model_id", json!("wrong")),
        ("model_id", json!(" gigaam-v3-e2e-rnnt")),
        ("threads", json!(0)),
        ("threads", json!(17)),
        ("threads", json!("4")),
        ("startup_timeout_seconds", json!(0)),
        ("request_timeout_seconds", json!(-1)),
        ("shutdown_timeout_seconds", json!(31)),
        ("unknown", json!(1)),
        ("executable", json!("/bin/true")),
    ] {
        let mut p = payload();
        p["stt"] = engine();
        p["stt"][key] = value;
        assert!(Settings::from_value(p).is_err(), "{key}");
    }
}
#[test]
fn invalid_recording_limits_are_rejected() {
    for (key, value) in [
        ("max_bytes", json!(0)),
        ("max_bytes", json!(4294967297u64)),
        ("max_duration_seconds", json!(0)),
        ("max_duration_seconds", json!(86401)),
        ("chunk_seconds", json!(0.9)),
        ("chunk_seconds", json!(61)),
        ("timeout_seconds", json!(0)),
    ] {
        let mut p = payload();
        p["stt"] = engine();
        p["stt"]["recording"] = json!({key:value});
        assert!(Settings::from_value(p).is_err(), "{key}");
    }
}
#[test]
fn invalid_stream_limits_are_rejected() {
    for (key, value) in [
        ("partial_interval_seconds", json!(0)),
        ("partial_interval_seconds", json!(6)),
        ("window_seconds", json!(1)),
        ("window_seconds", json!(31)),
        ("silence_seconds", json!(0)),
        ("silence_seconds", json!(4)),
        ("silence_threshold", json!(-0.1)),
        ("silence_threshold", json!(0.2)),
        ("max_chunk_seconds", json!(0.01)),
        ("max_chunk_seconds", json!(2)),
        ("queue_capacity", json!(0)),
        ("queue_capacity", json!(257)),
    ] {
        let mut p = payload();
        p["stt_streaming"] = engine();
        p["stt_streaming"][key] = value;
        assert!(Settings::from_value(p).is_err(), "{key}");
    }
}
#[test]
fn stream_intervals_fit_window() {
    let mut p = payload();
    p["stt_streaming"] = engine();
    p["stt_streaming"]["window_seconds"] = json!(2);
    p["stt_streaming"]["partial_interval_seconds"] = json!(3);
    assert!(Settings::from_value(p).is_err());
}
#[test]
fn legacy_whisper_settings_remain_valid() {
    let mut p = payload();
    p["stt"] = json!({"executable":std::env::temp_dir().join("whisper-server"),"model_path":std::env::temp_dir().join("ggml.bin"),"model_id":"whisper-large-v3-turbo"});
    assert_eq!(
        Settings::from_value(p)
            .unwrap()
            .stt
            .unwrap()
            .engine
            .provider
            .id(),
        "whisper.cpp"
    );
}
#[test]
fn unknown_log_level_is_rejected() {
    let mut p = payload();
    p["logging"]["level"] = json!("TRACE");
    assert!(Settings::from_value(p).is_err());
}
#[test]
fn api_socket_addresses_preserve_ipv4_and_ipv6() {
    for (host, expected) in [("127.0.0.1", "127.0.0.1:8765"), ("::1", "[::1]:8765")] {
        let mut payload = common::payload();
        payload["api"]["host"] = serde_json::json!(host);
        let settings = veles_core::core::configuration::Settings::from_value(payload).unwrap();
        assert_eq!(settings.api.socket_addr().unwrap().to_string(), expected);
    }
}
#[test]
fn gigaam_uses_managed_model_without_a_user_path() {
    let mut value = payload();
    value["stt"] = json!({"provider":"gigaam"});
    let settings = Settings::from_value(value).unwrap();
    assert!(settings.stt.unwrap().engine.model_path.is_none());
}

#[test]
fn whisper_requires_an_explicit_model_file() {
    let mut value = payload();
    value["stt"] = json!({"provider":"whisper.cpp","executable":std::env::temp_dir().join("whisper-server"),"model_id":"whisper"});
    assert!(Settings::from_value(value).is_err());
}

#[test]
fn diarization_requires_both_absolute_model_paths() {
    for diarization in [
        json!({"segmentation_model":"/tmp/seg.onnx"}),
        json!({"segmentation_model":"relative.onnx","embedding_model":"/tmp/emb.onnx"}),
        json!({"segmentation_model":"/tmp/seg.onnx","embedding_model":"/tmp/emb.onnx","unknown":true}),
    ] {
        let mut p = common::payload();
        p["stt"] = common::engine();
        p["stt"]["diarization"] = diarization;
        assert!(Settings::from_value(p).is_err());
    }
}
