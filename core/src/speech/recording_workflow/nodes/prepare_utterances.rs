use super::super::contracts::{SpeakerTimeline, SpeechAttribution};
use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::{
        contracts::{SAMPLE_RATE, SAMPLE_WIDTH},
        recordings::{PreparedAudio, pause_boundary},
    },
};
use std::collections::BTreeMap;

const MERGE_PAUSE_SECONDS: f64 = 0.3;
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Utterance {
    pub start: u32,
    pub end: u32,
    pub attribution: SpeechAttribution,
}
pub struct PrepareUtterancesInput {
    pub audio: PreparedAudio,
    pub timeline: SpeakerTimeline,
}
pub struct RecognitionPlan {
    pub audio: PreparedAudio,
    pub utterances: Vec<Utterance>,
}
pub fn prepare_utterances(
    input: PrepareUtterancesInput,
    context: &ExecutionContext,
) -> Result<RecognitionPlan> {
    let PrepareUtterancesInput {
        mut audio,
        timeline,
    } = input;
    let turns = label_turns(timeline, audio.total, context)?;
    let mut utterances = Vec::new();
    for turn in turns {
        let mut start = turn.start;
        while start < turn.end {
            context.check()?;
            let end = (start.saturating_add(audio.window)).min(turn.end);
            let boundary = if end < turn.end {
                let window = audio.read(start, end)?;
                let samples = crate::speech::audio::wav_samples(&window.content)?;
                let bytes: Vec<u8> = samples.into_iter().flat_map(i16::to_le_bytes).collect();
                start + (pause_boundary(&bytes) / SAMPLE_WIDTH) as u32
            } else {
                end
            };
            utterances.push(Utterance {
                start,
                end: boundary,
                attribution: turn.attribution,
            });
            start = boundary;
        }
    }
    Ok(RecognitionPlan { audio, utterances })
}

enum Boundary {
    Start(u32),
    End(u32),
}
/// Общие границы делят запись на непересекающиеся фрагменты; дубликаты одного
/// кластера не считаются вторым голосом. До подсчёта сохраняются все интервалы модели.
fn label_turns(
    timeline: SpeakerTimeline,
    total: u32,
    context: &ExecutionContext,
) -> Result<Vec<Utterance>> {
    let mut boundaries: BTreeMap<u32, Vec<Boundary>> = BTreeMap::new();
    for interval in timeline.intervals {
        context.check()?;
        let start = (interval.start_seconds * f64::from(SAMPLE_RATE)).round() as u32;
        let end = ((interval.end_seconds * f64::from(SAMPLE_RATE)).round() as u32).min(total);
        if end <= start {
            continue;
        }
        boundaries
            .entry(start)
            .or_default()
            .push(Boundary::Start(interval.speaker_id));
        boundaries
            .entry(end)
            .or_default()
            .push(Boundary::End(interval.speaker_id));
    }
    let mut active: BTreeMap<u32, usize> = BTreeMap::new();
    let mut speakers = BTreeMap::new();
    let mut turns: Vec<Utterance> = Vec::new();
    let mut start = 0;
    for (end, events) in boundaries {
        context.check()?;
        let attribution = match active.first_key_value() {
            None => None,
            Some((&cluster, _)) if active.len() == 1 => {
                let next = speakers.len() as u32 + 1;
                Some(SpeechAttribution::Speaker {
                    speaker_id: *speakers.entry(cluster).or_insert(next),
                })
            }
            Some(_) => Some(SpeechAttribution::Overlap),
        };
        if let Some(attribution) = attribution
            && end > start
        {
            let merge_gap = if attribution == SpeechAttribution::Overlap {
                0.
            } else {
                MERGE_PAUSE_SECONDS
            };
            if let Some(previous) = turns.last_mut()
                && previous.attribution == attribution
                && f64::from(start - previous.end) / f64::from(SAMPLE_RATE) <= merge_gap
            {
                previous.end = end;
            } else {
                turns.push(Utterance {
                    start,
                    end,
                    attribution,
                });
            }
        }
        for event in events {
            match event {
                Boundary::Start(speaker) => *active.entry(speaker).or_default() += 1,
                Boundary::End(speaker) => {
                    let count = active.get_mut(&speaker).ok_or_else(|| {
                        CoreError::new(ErrorCode::EngineFailed, "Нарушен порядок границ диаризации")
                    })?;
                    if *count == 1 {
                        active.remove(&speaker);
                    } else {
                        *count -= 1;
                    }
                }
            }
        }
        start = end;
    }
    Ok(turns)
}
