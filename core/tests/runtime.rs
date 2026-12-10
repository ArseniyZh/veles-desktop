mod common;
use common::Events;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};
use tokio::time::Instant;
use veles_core::{
    agents::{definition::AgentDefinition, registry::AgentRegistry},
    error::{CoreError, ErrorCode},
    runtime::{
        contracts::{AgentInvocation, ExecutionContext, RunEvent, RunResult, RunStatus},
        ports::ExecutableAgent,
        service::AgentRuntime,
    },
};
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Text {
    text: String,
}
fn definition(prefix: &str) -> Arc<dyn ExecutableAgent> {
    let prefix = prefix.to_owned();
    Arc::new(
        AgentDefinition::new("example", "Example", move |input: Text, _ctx| {
            let prefix = prefix.clone();
            async move {
                Ok(Text {
                    text: prefix + &input.text,
                })
            }
        })
        .unwrap(),
    )
}
fn invocation() -> AgentInvocation {
    AgentInvocation {
        agent_id: "example".into(),
        payload: json!({"text":"input"}),
    }
}
#[tokio::test]
async fn dependency_can_be_replaced_without_changing_runtime() {
    for prefix in ["first:", "second:"] {
        let runtime = AgentRuntime::new(Arc::new(
            AgentRegistry::new(vec![definition(prefix)]).unwrap(),
        ));
        let result = runtime
            .execute(invocation(), ExecutionContext::default())
            .await
            .unwrap();
        assert!(
            matches!(result,RunResult::Completed{output,..}if output["text"]==format!("{prefix}input"))
        );
    }
}
#[tokio::test]
async fn events_are_separate_from_output() {
    let events = Arc::new(Events::default());
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![definition("")]).unwrap()));
    assert!(matches!(
        runtime.execute(invocation(), context).await.unwrap(),
        RunResult::Completed { .. }
    ));
    let events = events.0.lock().unwrap();
    assert!(matches!(
        events.as_slice(),
        [
            RunEvent::Started { .. },
            RunEvent::Finished {
                status: RunStatus::Completed,
                ..
            }
        ]
    ));
}
#[tokio::test]
async fn unknown_agent_is_normalized() {
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![]).unwrap()));
    assert!(
        matches!(runtime.execute(invocation(),ExecutionContext::default()).await.unwrap(),RunResult::Failed{error,..}if error.code==ErrorCode::AgentNotFound)
    );
}
#[tokio::test]
async fn invalid_input_never_invokes_handler() {
    let calls = Arc::new(AtomicUsize::new(0));
    let capture = calls.clone();
    let agent = AgentDefinition::new("example", "Example", move |_input: Text, _ctx| {
        capture.fetch_add(1, Ordering::SeqCst);
        async { Ok(json!(null)) }
    })
    .unwrap();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![Arc::new(agent)]).unwrap()));
    let result = runtime
        .execute(
            AgentInvocation {
                agent_id: "example".into(),
                payload: json!({"text":1}),
            },
            ExecutionContext::default(),
        )
        .await
        .unwrap();
    assert!(matches!(result,RunResult::Failed{error,..}if error.code==ErrorCode::InvalidInput));
    assert_eq!(calls.load(Ordering::SeqCst), 0);
}
#[tokio::test]
async fn expected_error_preserves_message() {
    let agent = AgentDefinition::<Text, Text, _>::new("example", "Example", |_, _| async {
        Err(CoreError::new(ErrorCode::AgentFailed, "Безопасная ошибка"))
    })
    .unwrap();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![Arc::new(agent)]).unwrap()));
    assert!(
        matches!(runtime.execute(invocation(),ExecutionContext::default()).await.unwrap(),RunResult::Failed{error,..}if error.message=="Безопасная ошибка")
    );
}
#[tokio::test]
async fn unexpected_engine_error_is_not_hidden() {
    let agent = AgentDefinition::<Text, Text, _>::new("example", "Example", |_, _| async {
        Err(CoreError::new(
            ErrorCode::EngineTimeout,
            "Внутренний timeout",
        ))
    })
    .unwrap();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![Arc::new(agent)]).unwrap()));
    assert_eq!(
        runtime
            .execute(invocation(), ExecutionContext::default())
            .await
            .unwrap_err()
            .code,
        ErrorCode::EngineTimeout
    );
}
#[tokio::test]
async fn cancellation_has_distinct_result() {
    let context = ExecutionContext::default();
    context.cancellation.cancel();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![definition("")]).unwrap()));
    assert!(matches!(
        runtime.execute(invocation(), context).await.unwrap(),
        RunResult::Cancelled { .. }
    ));
}
#[tokio::test]
async fn expired_deadline_never_invokes_agent() {
    let context = ExecutionContext {
        deadline: Some(Instant::now() - Duration::from_secs(1)),
        ..Default::default()
    };
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![]).unwrap()));
    assert!(
        matches!(runtime.execute(invocation(),context).await.unwrap(),RunResult::Failed{error,..}if error.code==ErrorCode::DeadlineExceeded)
    );
}
struct CloseGuard(Arc<AtomicUsize>);
impl Drop for CloseGuard {
    fn drop(&mut self) {
        self.0.fetch_add(1, Ordering::SeqCst);
    }
}
#[tokio::test]
async fn deadline_drops_awaited_operation_resources() {
    let closed = Arc::new(AtomicUsize::new(0));
    let capture = closed.clone();
    let agent = AgentDefinition::<Text, Text, _>::new("example", "Example", move |_, _| {
        let guard = CloseGuard(capture.clone());
        async move {
            let _guard = guard;
            std::future::pending().await
        }
    })
    .unwrap();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![Arc::new(agent)]).unwrap()));
    let context = ExecutionContext {
        deadline: Some(Instant::now() + Duration::from_millis(20)),
        ..Default::default()
    };
    let result = runtime.execute(invocation(), context).await.unwrap();
    assert!(matches!(result,RunResult::Failed{error,..}if error.code==ErrorCode::DeadlineExceeded));
    assert_eq!(closed.load(Ordering::SeqCst), 1);
}
#[tokio::test]
async fn independent_runs_keep_cancellation_separate() {
    let runtime = Arc::new(AgentRuntime::new(Arc::new(
        AgentRegistry::new(vec![definition("prefix:")]).unwrap(),
    )));
    let first = ExecutionContext::default();
    first.cancellation.cancel();
    let second = ExecutionContext::default();
    let (a, b) = tokio::join!(
        runtime.execute(invocation(), first),
        runtime.execute(invocation(), second)
    );
    assert!(matches!(a.unwrap(), RunResult::Cancelled { .. }));
    assert!(matches!(b.unwrap(), RunResult::Completed { .. }));
}
#[test]
fn registry_rejects_duplicate_ids() {
    assert!(AgentRegistry::new(vec![definition("a"), definition("b")]).is_err());
}
#[test]
fn metadata_rejects_bad_ids() {
    for id in ["", " ", " example", "example "] {
        assert!(
            AgentDefinition::<Text, Text, _>::new(id, "Example", |_, _| async {
                Ok::<Text, CoreError>(Text {
                    text: String::new(),
                })
            })
            .is_err()
        );
    }
}
#[test]
fn result_status_cannot_be_overridden() {
    assert!(
        serde_json::from_value::<RunResult>(
            json!({"status":"other","run_id":uuid::Uuid::new_v4()})
        )
        .is_err()
    );
}
#[tokio::test]
async fn aborted_task_reports_cancellation_after_resource_drop() {
    let events = Arc::new(Events::default());
    let closed = Arc::new(AtomicUsize::new(0));
    let capture = closed.clone();
    let (started, ready) = tokio::sync::oneshot::channel();
    let started = Arc::new(std::sync::Mutex::new(Some(started)));
    let agent = AgentDefinition::<Text, Text, _>::new("example", "Example", move |_, _| {
        let guard = CloseGuard(capture.clone());
        let signal = started.clone();
        async move {
            let _guard = guard;
            signal.lock().unwrap().take().unwrap().send(()).unwrap();
            std::future::pending().await
        }
    })
    .unwrap();
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![Arc::new(agent)]).unwrap()));
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    let task = tokio::spawn(async move { runtime.execute(invocation(), context).await });
    ready.await.unwrap();
    task.abort();
    assert!(task.await.unwrap_err().is_cancelled());
    assert_eq!(closed.load(Ordering::SeqCst), 1);
    assert!(matches!(
        events.0.lock().unwrap().last(),
        Some(RunEvent::Finished {
            status: RunStatus::Cancelled,
            ..
        })
    ));
}
#[derive(Default)]
struct RejectFinished {
    fallback: std::sync::Mutex<Vec<RunEvent>>,
}
#[async_trait::async_trait]
impl veles_core::runtime::contracts::EventSink for RejectFinished {
    async fn publish(&self, event: RunEvent) -> veles_core::error::Result<()> {
        if matches!(event, RunEvent::Finished { .. }) {
            Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Не удалось доставить событие",
            ))
        } else {
            Ok(())
        }
    }
    fn publish_on_drop(&self, event: RunEvent) {
        self.fallback.lock().unwrap().push(event);
    }
}
#[tokio::test]
async fn event_delivery_error_does_not_report_execution_as_cancelled() {
    let events = Arc::new(RejectFinished::default());
    let context = ExecutionContext {
        events: events.clone(),
        ..Default::default()
    };
    let runtime = AgentRuntime::new(Arc::new(AgentRegistry::new(vec![definition("")]).unwrap()));
    assert_eq!(
        runtime
            .execute(invocation(), context)
            .await
            .unwrap_err()
            .code,
        ErrorCode::EngineFailed
    );
    assert!(events.fallback.lock().unwrap().is_empty());
}
