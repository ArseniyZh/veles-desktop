mod common;
use async_trait::async_trait;
use common::settings;
use serde_json::json;
use std::sync::{Arc, Mutex};
use veles_core::{
    agents::definition::AgentDefinition,
    bootstrap::{
        application::CoreApplication,
        modules::{ApplicationModule, ModuleResource, OpenedModule},
    },
    error::{CoreError, ErrorCode, Result},
    runtime::{
        contracts::{AgentInvocation, ExecutionContext, RunResult},
        ports::ExecutableAgent,
    },
};
struct Resource {
    name: String,
    events: Arc<Mutex<Vec<String>>>,
    closed: bool,
}
#[async_trait]
impl ModuleResource for Resource {
    async fn close(&mut self) -> Result<()> {
        self.abort();
        Ok(())
    }
    fn abort(&mut self) {
        if !self.closed {
            self.events
                .lock()
                .unwrap()
                .push(format!("close:{}", self.name));
            self.closed = true;
        }
    }
}
struct Module {
    name: String,
    events: Arc<Mutex<Vec<String>>>,
    duplicate: bool,
    fail: bool,
}
#[async_trait]
impl ApplicationModule for Module {
    async fn open(&self) -> Result<OpenedModule> {
        self.events
            .lock()
            .unwrap()
            .push(format!("open:{}", self.name));
        let mut resource = Resource {
            name: self.name.clone(),
            events: self.events.clone(),
            closed: false,
        };
        if self.fail {
            resource.abort();
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Ошибка открытия модуля",
            ));
        }
        let id = if self.duplicate {
            "example"
        } else {
            &self.name
        };
        let agent: Arc<dyn ExecutableAgent> = Arc::new(
            AgentDefinition::<serde_json::Value, serde_json::Value, _>::new(
                id,
                "Example",
                |input: serde_json::Value, _| async move { Ok(input) },
            )
            .unwrap(),
        );
        Ok(OpenedModule::new(vec![agent], Box::new(resource)))
    }
}
fn module(name: &str, events: &Arc<Mutex<Vec<String>>>) -> Arc<dyn ApplicationModule> {
    Arc::new(Module {
        name: name.into(),
        events: events.clone(),
        duplicate: false,
        fail: false,
    })
}
#[tokio::test]
async fn module_registration_connects_agent_to_runtime() {
    let events = Arc::new(Mutex::new(vec![]));
    let app = CoreApplication::assemble(settings(), vec![module("example", &events)])
        .await
        .unwrap();
    let result = app
        .runtime
        .execute(
            AgentInvocation {
                agent_id: "example".into(),
                payload: json!({"value":42}),
            },
            ExecutionContext::default(),
        )
        .await
        .unwrap();
    assert!(matches!(result,RunResult::Completed{output,..}if output["value"]==42));
    app.close().await.unwrap();
}
#[tokio::test]
async fn modules_close_in_reverse_order() {
    let events = Arc::new(Mutex::new(vec![]));
    let app = CoreApplication::assemble(
        settings(),
        vec![module("first", &events), module("second", &events)],
    )
    .await
    .unwrap();
    app.close().await.unwrap();
    app.close().await.unwrap();
    assert_eq!(
        *events.lock().unwrap(),
        vec!["open:first", "open:second", "close:second", "close:first"]
    );
}
#[tokio::test]
async fn startup_failure_rolls_back_resources() {
    let events = Arc::new(Mutex::new(vec![]));
    let failure = Arc::new(Module {
        name: "second".into(),
        events: events.clone(),
        duplicate: false,
        fail: true,
    });
    assert!(
        CoreApplication::assemble(settings(), vec![module("first", &events), failure])
            .await
            .is_err()
    );
    assert_eq!(
        *events.lock().unwrap(),
        vec!["open:first", "open:second", "close:second", "close:first"]
    );
}
#[tokio::test]
async fn duplicate_registration_rolls_back_resources() {
    let events = Arc::new(Mutex::new(vec![]));
    let duplicate = |name: &str| -> Arc<dyn ApplicationModule> {
        Arc::new(Module {
            name: name.into(),
            events: events.clone(),
            duplicate: true,
            fail: false,
        })
    };
    assert!(
        CoreApplication::assemble(settings(), vec![duplicate("first"), duplicate("second")])
            .await
            .is_err()
    );
    assert_eq!(
        *events.lock().unwrap(),
        vec!["open:first", "open:second", "close:second", "close:first"]
    );
}
#[tokio::test]
async fn instances_have_separate_registries() {
    let events = Arc::new(Mutex::new(vec![]));
    let a = CoreApplication::assemble(settings(), vec![module("example", &events)])
        .await
        .unwrap();
    let b = CoreApplication::assemble(settings(), vec![]).await.unwrap();
    assert_eq!(a.agents.metadata().len(), 1);
    assert!(b.agents.metadata().is_empty());
    a.close().await.unwrap();
    b.close().await.unwrap();
}
#[tokio::test]
async fn dropping_application_aborts_resources_in_reverse_order() {
    let events = Arc::new(Mutex::new(vec![]));
    let app = CoreApplication::assemble(
        settings(),
        vec![module("first", &events), module("second", &events)],
    )
    .await
    .unwrap();
    drop(app);
    assert_eq!(
        *events.lock().unwrap(),
        vec!["open:first", "open:second", "close:second", "close:first"]
    );
}
#[tokio::test]
async fn cancelling_application_task_releases_modules() {
    let events = Arc::new(Mutex::new(vec![]));
    let shared = events.clone();
    let (started, ready) = tokio::sync::oneshot::channel();
    let task = tokio::spawn(async move {
        let _app = CoreApplication::assemble(
            settings(),
            vec![module("first", &shared), module("second", &shared)],
        )
        .await
        .unwrap();
        started.send(()).unwrap();
        std::future::pending::<()>().await;
    });
    ready.await.unwrap();
    task.abort();
    assert!(task.await.unwrap_err().is_cancelled());
    assert_eq!(
        *events.lock().unwrap(),
        vec!["open:first", "open:second", "close:second", "close:first"]
    );
}
