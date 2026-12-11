use std::ffi::c_void;
#[derive(Clone, Copy)]
#[repr(C)]
pub struct Segment {
    start: f32,
    end: f32,
    speaker: i32,
    confidence: f32,
}
#[unsafe(no_mangle)]
pub extern "C" fn SherpaOnnxCreateOfflineSpeakerDiarization(_: *const c_void) -> *const c_void {
    Box::into_raw(Box::new(0u8)).cast()
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn SherpaOnnxDestroyOfflineSpeakerDiarization(p: *mut c_void) {
    unsafe {
        drop(Box::from_raw(p.cast::<u8>()));
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn SherpaOnnxOfflineSpeakerDiarizationProcess(
    _: *const c_void,
    _: *const f32,
    n: i32,
) -> *const Segment {
    if let Some(path) = std::env::var_os("VELES_TEST_DIARIZER_PID") {
        std::fs::write(path, std::process::id().to_string()).unwrap();
        std::thread::sleep(std::time::Duration::from_secs(60));
    }
    Box::into_raw(Box::new(Segment {
        start: 0.,
        end: n as f32 / 16000.,
        speaker: 7,
        confidence: -2.,
    }))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn SherpaOnnxOfflineSpeakerDiarizationDestroyResult(p: *mut Segment) {
    unsafe {
        drop(Box::from_raw(p));
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(
    _: *const Segment,
) -> i32 {
    1
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(
    p: *const Segment,
) -> *const Segment {
    Box::into_raw(Box::new(unsafe { *p }))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn SherpaOnnxOfflineSpeakerDiarizationDestroySegment(p: *mut Segment) {
    unsafe {
        drop(Box::from_raw(p));
    }
}
