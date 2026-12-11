use crate::bootstrap::modules::{ApplicationModule, ModuleStack};
use crate::{
    agents::{registry::AgentRegistry, transcribe::transcription_definition},
    core::configuration::{EngineSettings, Provider, Settings},
    error::{CoreError, ErrorCode, Result},
    models::{
        contracts::{ModelConnector, ModelReference},
        factory::ModelConnectionFactory,
    },
    runtime::service::AgentRuntime,
    speech::{
        adapters::diarization::SherpaDiarizer,
        adapters::{
            gigaam::connection::GigaAmConnection, whisper_cpp::connection::WhisperCppConnection,
        },
        contracts::{SpeechRecognizer, SpeechServices},
        recording_workflow::{RecordingWorkflow, contracts::SpeakerDiarizer},
        streaming::WindowedStreamingRecognizer,
    },
};
use async_trait::async_trait;
use std::sync::Arc;
use tokio::sync::Mutex;
struct SpeechConnector {
    settings: EngineSettings,
}
#[async_trait]
impl ModelConnector<dyn SpeechRecognizer> for SpeechConnector {
    async fn connect(&self, reference: &ModelReference) -> Result<Arc<dyn SpeechRecognizer>> {
        if reference.provider_id != self.settings.provider.id()
            || reference.model_id != self.settings.model_id
        {
            return Err(CoreError::new(
                ErrorCode::Configuration,
                "Запрошенная модель не соответствует настройкам STT",
            ));
        }
        match self.settings.provider {
            Provider::GigaAm => Ok(Arc::new(GigaAmConnection::new(self.settings.clone())?)),
            Provider::WhisperCpp => Ok(Arc::new(WhisperCppConnection::new(self.settings.clone())?)),
        }
    }
}
async fn connect(settings: &EngineSettings) -> Result<Arc<dyn SpeechRecognizer>> {
    let reference = ModelReference::new(settings.provider.id(), settings.model_id.clone())?;
    let connector: Arc<dyn ModelConnector<dyn SpeechRecognizer>> = Arc::new(SpeechConnector {
        settings: settings.clone(),
    });
    ModelConnectionFactory::new(vec![(reference.provider_id.clone(), connector)])?
        .connect(&reference)
        .await
}
pub struct CoreApplication {
    pub settings: Settings,
    pub agents: Arc<AgentRegistry>,
    pub runtime: AgentRuntime,
    pub speech: SpeechServices,
    connections: Vec<Arc<dyn SpeechRecognizer>>,
    diarizer: Option<Arc<dyn SpeakerDiarizer>>,
    modules: Mutex<ModuleStack>,
}
impl CoreApplication {
    pub async fn assemble(
        settings: Settings,
        modules: Vec<Arc<dyn ApplicationModule>>,
    ) -> Result<Self> {
        let mut connections = Vec::new();
        let mut speech = SpeechServices::default();
        let mut definitions = Vec::new();
        let mut opened = ModuleStack::default();
        let mut diarizer = None;
        if let Some(options) = &settings.stt {
            let connection = connect(&options.engine).await?;
            connections.push(connection.clone());
            let speaker_model: Arc<dyn SpeakerDiarizer> = Arc::new(SherpaDiarizer::new(
                options.engine.clone(),
                options.diarization.clone(),
            ));
            diarizer = Some(speaker_model.clone());
            let transcriber = Arc::new(RecordingWorkflow {
                recognizer: connection,
                diarizer: speaker_model,
                settings: options.clone(),
            });
            definitions.push(transcription_definition(transcriber.clone())?);
            speech.recordings = Some(transcriber);
        }
        if let Some(options) = &settings.stt_streaming {
            let connection = connect(&options.engine).await?;
            connections.push(connection.clone());
            speech.streaming = Some(Arc::new(WindowedStreamingRecognizer {
                recognizer: connection,
                settings: options.clone(),
            }));
        }
        let assembled = async {
            for module in modules {
                let module = module.open().await?;
                definitions.extend(module.agents.iter().cloned());
                opened.opened.push(module);
            }
            AgentRegistry::new(definitions)
        }
        .await;
        let agents = match assembled {
            Ok(agents) => Arc::new(agents),
            Err(error) => {
                if let Err(cleanup) = opened.close().await {
                    tracing::error!(error=?cleanup,"Ошибка отката модулей");
                }
                for connection in connections.iter().rev() {
                    if let Err(cleanup) = connection.close().await {
                        tracing::error!(error=?cleanup,"Ошибка отката модели");
                    }
                }
                return Err(error);
            }
        };
        let runtime = AgentRuntime::new(agents.clone());
        Ok(Self {
            settings,
            agents,
            runtime,
            speech,
            connections,
            diarizer,
            modules: Mutex::new(opened),
        })
    }
    pub async fn close(&self) -> Result<()> {
        let mut first = self.modules.lock().await.close().await.err();
        if let Some(diarizer) = &self.diarizer
            && let Err(error) = diarizer.close().await
        {
            if first.is_none() {
                first = Some(error);
            } else {
                tracing::error!(error=?error,"Ошибка закрытия диаризатора");
            }
        }
        for connection in self.connections.iter().rev() {
            if let Err(error) = connection.close().await {
                if first.is_none() {
                    first = Some(error);
                } else {
                    tracing::error!(error=?error,"Ошибка закрытия подключения");
                }
            }
        }
        first.map_or(Ok(()), Err)
    }
}
