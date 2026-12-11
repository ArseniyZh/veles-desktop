use crate::error::{CoreError, ErrorCode, Result};
use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use std::{future::Future, sync::Arc};
use tokio::time::Instant;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RunStatus {
    Completed,
    Failed,
    Cancelled,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum RunEvent {
    Started {
        run_id: Uuid,
        agent_id: String,
    },
    Progress {
        run_id: Uuid,
        message: String,
    },
    Finished {
        run_id: Uuid,
        status: RunStatus,
    },
    Stage {
        run_id: Uuid,
        node: String,
        status: StageStatus,
    },
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StageStatus {
    Started,
    Completed,
    Failed,
    Cancelled,
}
#[async_trait]
pub trait EventSink: Send + Sync {
    async fn publish(&self, event: RunEvent) -> Result<()>;
    fn publish_on_drop(&self, event: RunEvent);
}
pub struct LogEvents;
#[async_trait]
impl EventSink for LogEvents {
    fn publish_on_drop(&self, event: RunEvent) {
        tracing::debug!(event=?event,"Выполнение прервано");
    }
    async fn publish(&self, event: RunEvent) -> Result<()> {
        match event {
            RunEvent::Progress { message, .. } => tracing::info!("{message}"),
            RunEvent::Stage {
                run_id,
                node,
                status,
            } => tracing::info!(%run_id, %node, ?status, "Стадия обработки записи"),
            _ => {}
        }
        Ok(())
    }
}
#[derive(Clone)]
pub struct ExecutionContext {
    pub run_id: Uuid,
    pub cancellation: CancellationToken,
    pub events: Arc<dyn EventSink>,
    pub deadline: Option<Instant>,
}
impl Default for ExecutionContext {
    fn default() -> Self {
        Self {
            run_id: Uuid::new_v4(),
            cancellation: CancellationToken::new(),
            events: Arc::new(LogEvents),
            deadline: None,
        }
    }
}
impl ExecutionContext {
    pub fn check(&self) -> Result<()> {
        if self.cancellation.is_cancelled() {
            return Err(CoreError::new(ErrorCode::Cancelled, "Выполнение отменено"));
        }
        if self.deadline.is_some_and(|d| Instant::now() >= d) {
            return Err(CoreError::new(
                ErrorCode::DeadlineExceeded,
                "Истёк срок выполнения запуска",
            ));
        }
        Ok(())
    }
    pub async fn run<T>(&self, operation: impl Future<Output = Result<T>>) -> Result<T> {
        self.check()?;
        let deadline = async {
            if let Some(d) = self.deadline {
                tokio::time::sleep_until(d).await;
            } else {
                std::future::pending::<()>().await;
            }
        };
        let result = tokio::select! {biased;
            _=self.cancellation.cancelled()=>Err(CoreError::new(ErrorCode::Cancelled,"Выполнение отменено")),
            _=deadline=>Err(CoreError::new(ErrorCode::DeadlineExceeded,"Истёк срок выполнения запуска")),
            result=operation=>result,
        }?;
        self.check()?;
        Ok(result)
    }
    pub async fn progress(&self, message: impl Into<String>) -> Result<()> {
        self.events
            .publish(RunEvent::Progress {
                run_id: self.run_id,
                message: message.into(),
            })
            .await
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AgentInvocation {
    pub agent_id: String,
    pub payload: serde_json::Value,
}
#[derive(Debug, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum RunResult {
    Completed {
        run_id: Uuid,
        output: serde_json::Value,
    },
    Failed {
        run_id: Uuid,
        error: RunError,
    },
    Cancelled {
        run_id: Uuid,
    },
}
#[derive(Debug, Serialize, Deserialize)]
pub struct RunError {
    pub code: ErrorCode,
    pub message: String,
    pub retryable: bool,
}
