mod common;
use async_trait::async_trait;
use common::Recognizer;
use std::sync::{Arc, atomic::Ordering};
use veles_core::{
    error::Result,
    models::{
        contracts::{ModelConnector, ModelReference},
        factory::ModelConnectionFactory,
    },
};
struct Connector(Arc<Recognizer>);
#[async_trait]
impl ModelConnector<Recognizer> for Connector {
    async fn connect(&self, _reference: &ModelReference) -> Result<Arc<Recognizer>> {
        Ok(self.0.clone())
    }
}
#[tokio::test]
async fn factory_selects_registered_connector() {
    let model = Recognizer::new();
    let connector: Arc<dyn ModelConnector<Recognizer>> = Arc::new(Connector(model.clone()));
    let factory = ModelConnectionFactory::new(vec![("test".into(), connector)]).unwrap();
    let result = factory
        .connect(&ModelReference::new("test", "test").unwrap())
        .await
        .unwrap();
    assert!(Arc::ptr_eq(&model, &result));
}
#[test]
fn duplicate_registration_is_rejected() {
    let connector: Arc<dyn ModelConnector<Recognizer>> = Arc::new(Connector(Recognizer::new()));
    assert!(
        ModelConnectionFactory::new(vec![
            ("test".into(), connector.clone()),
            ("test".into(), connector)
        ])
        .is_err()
    );
}
#[tokio::test]
async fn missing_provider_is_explicit() {
    let factory = ModelConnectionFactory::<Recognizer>::new(vec![]).unwrap();
    assert!(
        factory
            .connect(&ModelReference::new("missing", "test").unwrap())
            .await
            .is_err()
    );
}
#[tokio::test]
async fn mismatched_connection_is_rejected_and_closed() {
    let model = Recognizer::new();
    let connector: Arc<dyn ModelConnector<Recognizer>> = Arc::new(Connector(model.clone()));
    let factory = ModelConnectionFactory::new(vec![("test".into(), connector)]).unwrap();
    assert!(
        factory
            .connect(&ModelReference::new("test", "different").unwrap())
            .await
            .is_err()
    );
    assert_eq!(model.closed.load(Ordering::SeqCst), 1);
}
#[test]
fn model_references_reject_empty_or_padded_identifiers() {
    for value in ["", " ", " test", "test "] {
        assert!(ModelReference::new(value, "test").is_err());
        assert!(ModelReference::new("test", value).is_err());
    }
}
#[test]
fn registration_rejects_bad_identifiers() {
    for value in ["", " ", " test", "test "] {
        let connector: Arc<dyn ModelConnector<Recognizer>> = Arc::new(Connector(Recognizer::new()));
        assert!(ModelConnectionFactory::new(vec![(value.into(), connector)]).is_err());
    }
}
