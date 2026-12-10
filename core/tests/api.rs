mod common;
use axum::{
    body::{Body, to_bytes},
    http::{Request, StatusCode},
};
use common::{TOKEN, settings};
use tower::ServiceExt;
use veles_core::api::application::create_app;
#[tokio::test]
async fn endpoints_require_token() {
    for path in ["/api/v1/health", "/api/v1/version"] {
        for token in [None, Some("wrong"), Some("Basic test"), Some("Bearer ")] {
            let mut request = Request::builder().uri(path);
            if let Some(token) = token {
                request = request.header("authorization", token);
            }
            let response = create_app(&settings())
                .oneshot(request.body(Body::empty()).unwrap())
                .await
                .unwrap();
            assert_eq!(response.status(), StatusCode::UNAUTHORIZED);
            assert_eq!(response.headers()["www-authenticate"], "Bearer");
            assert_eq!(
                &to_bytes(response.into_body(), 1024).await.unwrap()[..],
                b"{\"detail\":\"Unauthorized\"}"
            );
        }
    }
}
#[tokio::test]
async fn health_and_version_match_contract() {
    for (path, expected) in [
        ("/api/v1/health", serde_json::json!({"status":"ok"})),
        (
            "/api/v1/version",
            serde_json::json!({"core_version":"0.1.0","protocol_version":1}),
        ),
    ] {
        let request = Request::builder()
            .uri(path)
            .header("authorization", format!("Bearer {TOKEN}"))
            .body(Body::empty())
            .unwrap();
        let response = create_app(&settings()).oneshot(request).await.unwrap();
        assert_eq!(response.status(), StatusCode::OK);
        let body = to_bytes(response.into_body(), 1024).await.unwrap();
        assert_eq!(
            serde_json::from_slice::<serde_json::Value>(&body).unwrap(),
            expected
        );
    }
}
#[tokio::test]
async fn unimplemented_endpoints_are_unavailable() {
    for path in [
        "/docs",
        "/openapi.json",
        "/api/v1/agents",
        "/api/v1/transcribe",
    ] {
        let response = create_app(&settings())
            .oneshot(Request::builder().uri(path).body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::NOT_FOUND);
    }
}
#[tokio::test]
async fn instances_keep_auth_separate() {
    let first = settings();
    let mut payload = common::payload();
    payload["api"]["auth_token"] = serde_json::json!("another-token-with-at-least-32-characters");
    let second = veles_core::core::configuration::Settings::from_value(payload).unwrap();
    for (s, status) in [
        (&first, StatusCode::OK),
        (&second, StatusCode::UNAUTHORIZED),
    ] {
        let response = create_app(s)
            .oneshot(
                Request::builder()
                    .uri("/api/v1/health")
                    .header("authorization", format!("Bearer {TOKEN}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(response.status(), status);
    }
}
