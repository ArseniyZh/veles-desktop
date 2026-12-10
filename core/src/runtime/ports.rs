use crate::{error::Result, runtime::contracts::ExecutionContext};
use async_trait::async_trait;
use serde_json::Value;
use std::sync::Arc;
#[async_trait]
pub trait ExecutableAgent: Send + Sync {
    fn id(&self) -> &str;
    fn name(&self) -> &str;
    async fn invoke(&self, payload: Value, context: ExecutionContext) -> Result<Value>;
}
pub trait AgentResolver: Send + Sync {
    fn resolve(&self, id: &str) -> Result<Arc<dyn ExecutableAgent>>;
}
