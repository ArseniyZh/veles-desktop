use crate::{error::Result, runtime::ports::ExecutableAgent};
use async_trait::async_trait;
use std::sync::Arc;

/// close завершает штатную работу; abort освобождает ресурс при прерывании async scope.
#[async_trait]
pub trait ModuleResource: Send + Sync {
    async fn close(&mut self) -> Result<()>;
    fn abort(&mut self);
}
pub struct OpenedModule {
    pub agents: Vec<Arc<dyn ExecutableAgent>>,
    resource: Option<Box<dyn ModuleResource>>,
}
impl OpenedModule {
    pub fn new(agents: Vec<Arc<dyn ExecutableAgent>>, resource: Box<dyn ModuleResource>) -> Self {
        Self {
            agents,
            resource: Some(resource),
        }
    }
    pub async fn close(&mut self) -> Result<()> {
        if let Some(resource) = &mut self.resource {
            resource.close().await?;
        }
        self.resource.take();
        Ok(())
    }
}
impl Drop for OpenedModule {
    fn drop(&mut self) {
        if let Some(resource) = &mut self.resource {
            resource.abort();
        }
    }
}
#[async_trait]
pub trait ApplicationModule: Send + Sync {
    async fn open(&self) -> Result<OpenedModule>;
}
#[derive(Default)]
pub(crate) struct ModuleStack {
    pub opened: Vec<OpenedModule>,
}
impl ModuleStack {
    pub async fn close(&mut self) -> Result<()> {
        let mut first = None;
        while let Some(mut module) = self.opened.pop() {
            if let Err(error) = module.close().await {
                if first.is_none() {
                    first = Some(error);
                } else {
                    tracing::error!(error=?error,"Ошибка закрытия модуля");
                }
            }
        }
        first.map_or(Ok(()), Err)
    }
}
impl Drop for ModuleStack {
    fn drop(&mut self) {
        while self.opened.pop().is_some() {}
    }
}
