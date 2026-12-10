use crate::core::configuration::Settings;
use axum::{
    Json, Router,
    extract::{Request, State},
    http::{StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::get,
};
use serde::Serialize;
use std::sync::Arc;
use subtle::ConstantTimeEq;
pub const PROTOCOL_VERSION: u32 = 1;
#[derive(Serialize)]
struct HealthResponse {
    status: &'static str,
}
#[derive(Serialize)]
struct VersionResponse {
    core_version: &'static str,
    protocol_version: u32,
}
#[derive(Serialize)]
struct ErrorResponse {
    detail: &'static str,
}
#[derive(Clone)]
struct AuthState {
    token: Arc<str>,
}
async fn authorize(State(state): State<AuthState>, request: Request, next: Next) -> Response {
    let supplied = request
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.split_once(' '))
        .filter(|(scheme, _)| scheme.eq_ignore_ascii_case("bearer"))
        .map(|(_, value)| value);
    if supplied.is_none_or(|value| !bool::from(value.as_bytes().ct_eq(state.token.as_bytes()))) {
        return (
            StatusCode::UNAUTHORIZED,
            [(header::WWW_AUTHENTICATE, "Bearer")],
            Json(ErrorResponse {
                detail: "Unauthorized",
            }),
        )
            .into_response();
    }
    next.run(request).await
}
pub fn create_app(settings: &Settings) -> Router {
    Router::new()
        .route(
            "/api/v1/health",
            get(|| async { Json(HealthResponse { status: "ok" }) }),
        )
        .route(
            "/api/v1/version",
            get(|| async {
                Json(VersionResponse {
                    core_version: env!("CARGO_PKG_VERSION"),
                    protocol_version: PROTOCOL_VERSION,
                })
            }),
        )
        .route_layer(middleware::from_fn_with_state(
            AuthState {
                token: settings.api.auth_token.expose().into(),
            },
            authorize,
        ))
}
