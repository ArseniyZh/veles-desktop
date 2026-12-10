use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::{contracts::ExecutionContext, ports::ExecutableAgent},
};
use async_trait::async_trait;
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;
use std::{future::Future, marker::PhantomData};

pub struct AgentDefinition<I, O, H> {
    id: String,
    name: String,
    handler: H,
    types: PhantomData<fn(I) -> O>,
}
impl<I, O, H> AgentDefinition<I, O, H> {
    pub fn new<F>(id: impl Into<String>, name: impl Into<String>, handler: H) -> Result<Self>
    where
        H: Fn(I, ExecutionContext) -> F,
        F: Future<Output = Result<O>>,
    {
        let id = id.into();
        let name = name.into();
        if id.trim().is_empty() || id != id.trim() || name.trim().is_empty() {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Метаданные агента не должны быть пустыми или содержать внешние пробелы",
            ));
        }
        Ok(Self {
            id,
            name,
            handler,
            types: PhantomData,
        })
    }
}
#[async_trait]
impl<I, O, H, F> ExecutableAgent for AgentDefinition<I, O, H>
where
    I: DeserializeOwned + Send + 'static,
    O: Serialize + Send + 'static,
    H: Fn(I, ExecutionContext) -> F + Send + Sync,
    F: Future<Output = Result<O>> + Send,
{
    fn id(&self) -> &str {
        &self.id
    }
    fn name(&self) -> &str {
        &self.name
    }
    async fn invoke(&self, payload: Value, context: ExecutionContext) -> Result<Value> {
        let input = serde_json::from_value(payload).map_err(|e| {
            CoreError::caused_by(
                ErrorCode::InvalidInput,
                "Вход не соответствует контракту агента",
                e,
            )
        })?;
        let output = (self.handler)(input, context).await?;
        serde_json::to_value(output).map_err(|e| {
            CoreError::caused_by(ErrorCode::AgentFailed, "Некорректный результат агента", e)
        })
    }
}
