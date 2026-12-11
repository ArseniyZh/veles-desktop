use super::{
    super::{
        blocking,
        contracts::{DiarizedSegment, DiarizedTranscript, SpeechAttribution},
    },
    prepare_utterances::RecognitionPlan,
};
use crate::{
    error::Result,
    runtime::contracts::ExecutionContext,
    speech::contracts::{
        RecognitionRequest, SAMPLE_RATE, SpeechLanguage, SpeechRecognizer, Timing,
    },
};

pub struct TranscribeUtterancesInput {
    pub plan: RecognitionPlan,
    pub language: Option<SpeechLanguage>,
}
pub async fn transcribe_utterances(
    input: TranscribeUtterancesInput,
    recognizer: &dyn SpeechRecognizer,
    context: &ExecutionContext,
) -> Result<DiarizedTranscript> {
    let RecognitionPlan {
        mut audio,
        utterances,
    } = input.plan;
    let mut transcript = DiarizedTranscript::default();
    for utterance in utterances {
        context.check()?;
        let (reader, chunk) = blocking(
            move || {
                let chunk = audio.read(utterance.start, utterance.end)?;
                Ok((audio, chunk))
            },
            context,
        )
        .await?;
        audio = reader;
        if chunk.silent {
            continue;
        }
        let result = context
            .run(recognizer.transcribe(
                RecognitionRequest {
                    audio: chunk,
                    language: input.language,
                },
                context,
            ))
            .await?;
        let text = result.text.trim();
        if text.is_empty() && utterance.attribution != SpeechAttribution::Overlap {
            continue;
        }
        transcript.segments.push(DiarizedSegment {
            start_seconds: f64::from(utterance.start) / f64::from(SAMPLE_RATE),
            end_seconds: f64::from(utterance.end) / f64::from(SAMPLE_RATE),
            attribution: utterance.attribution,
            text: text.to_owned(),
            // Таймкод описывает фрагмент диаризации, а не точное выравнивание слов.
            timing: Timing::Chunk,
        });
    }
    transcript.text = transcript
        .segments
        .iter()
        .map(|s| s.text.as_str())
        .collect::<Vec<_>>()
        .join("\n");
    Ok(transcript)
}
