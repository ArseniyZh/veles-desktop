use crate::{
    error::{ErrorCode, Result},
    runtime::{
        contracts::{AgentInvocation, ExecutionContext, RunError, RunEvent, RunResult, RunStatus},
        ports::AgentResolver,
    },
};
use std::sync::Arc;
struct FinishGuard {
    context: ExecutionContext,
    finished: bool,
}
impl Drop for FinishGuard {
    fn drop(&mut self) {
        if !self.finished {
            let status = if std::thread::panicking() {
                RunStatus::Failed
            } else {
                RunStatus::Cancelled
            };
            self.context.events.publish_on_drop(RunEvent::Finished {
                run_id: self.context.run_id,
                status,
            });
        }
    }
}
pub struct AgentRuntime {
    agents: Arc<dyn AgentResolver>,
}
impl AgentRuntime {
    pub fn new(agents: Arc<dyn AgentResolver>) -> Self {
        Self { agents }
    }
    pub async fn execute(
        &self,
        invocation: AgentInvocation,
        context: ExecutionContext,
    ) -> Result<RunResult> {
        context
            .events
            .publish(RunEvent::Started {
                run_id: context.run_id,
                agent_id: invocation.agent_id.clone(),
            })
            .await?;
        let mut finish = FinishGuard {
            context: context.clone(),
            finished: false,
        };
        let result = context
            .run(async {
                let agent = self.agents.resolve(&invocation.agent_id)?;
                agent.invoke(invocation.payload, context.clone()).await
            })
            .await;
        let status = match &result {
            Ok(_) => RunStatus::Completed,
            Err(e) if e.code == ErrorCode::Cancelled => RunStatus::Cancelled,
            Err(_) => RunStatus::Failed,
        };
        let delivery = context
            .events
            .publish(RunEvent::Finished {
                run_id: context.run_id,
                status,
            })
            .await;
        finish.finished = true;
        delivery?;
        Ok(match result {
            Ok(output) => RunResult::Completed {
                run_id: context.run_id,
                output,
            },
            Err(e) if e.code == ErrorCode::Cancelled => RunResult::Cancelled {
                run_id: context.run_id,
            },
            Err(e)
                if matches!(
                    e.code,
                    ErrorCode::AgentNotFound
                        | ErrorCode::InvalidInput
                        | ErrorCode::AgentFailed
                        | ErrorCode::DeadlineExceeded
                ) =>
            {
                RunResult::Failed {
                    run_id: context.run_id,
                    error: RunError {
                        code: e.code,
                        message: e.message,
                        retryable: false,
                    },
                }
            }
            Err(e) => return Err(e),
        })
    }
}
