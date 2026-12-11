use crate::{
    error::{CoreError, ErrorCode, Result},
    models::contracts::{ModelConnection, ModelConnector, ModelReference},
};
use std::{collections::HashMap, sync::Arc};
pub struct ModelConnectionFactory<C: ModelConnection + ?Sized> {
    providers: HashMap<String, Arc<dyn ModelConnector<C>>>,
}
impl<C: ModelConnection + ?Sized> ModelConnectionFactory<C> {
    pub fn new(providers: Vec<(String, Arc<dyn ModelConnector<C>>)>) -> Result<Self> {
        let mut map = HashMap::new();
        for (id, connector) in providers {
            if id.trim().is_empty() || id != id.trim() || map.insert(id, connector).is_some() {
                return Err(CoreError::new(
                    ErrorCode::Configuration,
                    "Некорректная или повторная регистрация провайдера",
                ));
            }
        }
        Ok(Self { providers: map })
    }
    pub async fn connect(&self, reference: &ModelReference) -> Result<Arc<C>> {
        let connection = self
            .providers
            .get(&reference.provider_id)
            .ok_or_else(|| {
                CoreError::new(
                    ErrorCode::ModelUnavailable,
                    "Провайдер модели не зарегистрирован",
                )
            })?
            .connect(reference)
            .await?;
        if connection.reference() != reference {
            if let Err(error) = connection.close().await {
                tracing::error!(error=?error,"Ошибка закрытия подключения с неверной моделью");
            }
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Адаптер вернул подключение к другой модели",
            ));
        }
        Ok(connection)
    }
}
