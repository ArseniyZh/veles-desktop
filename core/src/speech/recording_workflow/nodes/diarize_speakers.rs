use crate::{
    error::{CoreError, ErrorCode, Result},
    runtime::contracts::ExecutionContext,
    speech::recording_workflow::contracts::{AudioInfo, SpeakerDiarizer, SpeakerTimeline},
};
const MAX_BOUNDARY_OVERRUN_SECONDS: f64 = 0.1;
pub async fn diarize_speakers(
    audio: AudioInfo,
    diarizer: &dyn SpeakerDiarizer,
    context: &ExecutionContext,
) -> Result<SpeakerTimeline> {
    let duration = audio.duration_seconds;
    let timeline = context.run(diarizer.diarize(audio, context)).await?;
    for interval in &timeline.intervals {
        if !interval.start_seconds.is_finite()
            || !interval.end_seconds.is_finite()
            || interval.start_seconds < 0.
            || interval.end_seconds <= interval.start_seconds
            || interval.start_seconds >= duration
            || interval.end_seconds > duration + MAX_BOUNDARY_OVERRUN_SECONDS
        {
            return Err(CoreError::new(
                ErrorCode::EngineFailed,
                "Диаризатор вернул некорректные интервалы",
            ));
        }
    }
    Ok(timeline)
}
