use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::ports::{AgentResolver, ExecutableAgent},
};
use std::{collections::BTreeMap, sync::Arc};
pub struct AgentRegistry {
    definitions: BTreeMap<String, Arc<dyn ExecutableAgent>>,
}
impl AgentRegistry {
    pub fn new(definitions: Vec<Arc<dyn ExecutableAgent>>) -> Result<Self> {
        let mut agents = BTreeMap::new();
        for definition in definitions {
            if agents
                .insert(definition.id().to_owned(), definition)
                .is_some()
            {
                return Err(CoreError::new(
                    ErrorCode::Configuration,
                    "Повторная регистрация идентификатора агента",
                ));
            }
        }
        Ok(Self {
            definitions: agents,
        })
    }
    pub fn metadata(&self) -> Vec<(&str, &str)> {
        self.definitions
            .values()
            .map(|a| (a.id(), a.name()))
            .collect()
    }
}
impl AgentResolver for AgentRegistry {
    fn resolve(&self, id: &str) -> Result<Arc<dyn ExecutableAgent>> {
        self.definitions
            .get(id)
            .cloned()
            .ok_or_else(|| CoreError::new(ErrorCode::AgentNotFound, "Агент не зарегистрирован"))
    }
}
