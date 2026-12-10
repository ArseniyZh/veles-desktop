use crate::error::{CoreError, ErrorCode, Result};
use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use std::sync::Arc;
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModelReference {
    pub provider_id: String,
    pub model_id: String,
}
impl ModelReference {
    pub fn new(provider_id: impl Into<String>, model_id: impl Into<String>) -> Result<Self> {
        let reference = Self {
            provider_id: provider_id.into(),
            model_id: model_id.into(),
        };
        if [&reference.provider_id, &reference.model_id]
            .iter()
            .any(|v| v.trim().is_empty() || v.as_str() != v.trim())
        {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Идентификаторы провайдера и модели должны быть непустыми без внешних пробелов",
            ));
        }
        Ok(reference)
    }
}
#[async_trait]
pub trait ModelConnection: Send + Sync {
    fn reference(&self) -> &ModelReference;
    async fn close(&self) -> Result<()>;
}
#[async_trait]
pub trait ModelConnector<C: ?Sized>: Send + Sync {
    async fn connect(&self, reference: &ModelReference) -> Result<Arc<C>>;
}
