#![allow(non_snake_case, clippy::missing_safety_doc)]

use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

use arko_engine::engine_api::{
    ARKO_APP_ABI_VERSION, ARKO_APP_START_OK, ArkoAppAbiVersionFn, ArkoAppStartFailureTextFn,
    ArkoAppStartFn, ArkoAppStopFn, ArkoEngineApi,
};

#[cfg_attr(not(any(target_os = "linux", windows)), path = "unsupported.rs")]
mod platform;

#[cfg(windows)]
pub use platform::{
    ArdiaAppPreTranslateMessage, ArdiaAppStartFailure, ArkoAppPreTranslateMessage,
    ArkoAppStartFailure,
};

pub const START_REFUSED: i32 = 1;
pub const START_PANICKED: i32 = 2;
pub const START_AGAIN: i32 = 3;

static STARTED: AtomicBool = AtomicBool::new(false);
static FAILURE: Mutex<Option<&'static CStr>> = Mutex::new(None);

const _: ArkoAppAbiVersionFn = ArkoAppAbiVersion;
const _: ArkoAppStartFn = ArkoAppStart;
const _: ArkoAppStopFn = ArkoAppStop;
const _: ArkoAppStartFailureTextFn = ArkoAppStartFailureText;

fn remember_failure(text: &str) {
    let clean: String = text.chars().filter(|c| *c != '\0').collect();
    log::error!("the app refused to start: {clean}");
    platform::remember_wide_failure(&clean);
    let narrow: &'static CStr =
        Box::leak(CString::new(clean).unwrap_or_default().into_boxed_c_str());
    if let Ok(mut slot) = FAILURE.lock() {
        *slot = Some(narrow);
    }
}

fn refuse(code: i32, text: &str) -> i32 {
    remember_failure(text);
    code
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArkoAppAbiVersion() -> u32 {
    ARKO_APP_ABI_VERSION
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArkoAppStart(engine: *const ArkoEngineApi) -> i32 {
    if STARTED.swap(true, Ordering::AcqRel) {
        return refuse(START_AGAIN, "the app was already started in this process");
    }
    let started = catch_unwind(AssertUnwindSafe(|| unsafe { platform::start(engine) }));
    let code = match started {
        Ok(Ok(())) => return ARKO_APP_START_OK,
        Ok(Err(problem)) => refuse(START_REFUSED, &format!("{problem:#}")),
        Err(_) => refuse(START_PANICKED, "the app panicked while it started"),
    };
    if catch_unwind(tear_down).is_err() {
        log::error!("the app panicked while undoing a refused start");
    }
    arko_app::logging::flush();
    code
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArkoAppStop() {
    if catch_unwind(tear_down).is_err() {
        log::error!("the app panicked while it stopped");
    }
    arko_app::logging::flush();
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArkoAppStartFailureText() -> *const c_char {
    let failure = catch_unwind(|| FAILURE.lock().ok().and_then(|slot| *slot))
        .ok()
        .flatten();
    failure.map_or(c"".as_ptr(), CStr::as_ptr)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArdiaAppAbiVersion() -> u32 {
    unsafe { ArkoAppAbiVersion() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArdiaAppStart(engine: *const ArkoEngineApi) -> i32 {
    unsafe { ArkoAppStart(engine) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArdiaAppStop() {
    unsafe { ArkoAppStop() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ArdiaAppStartFailureText() -> *const c_char {
    unsafe { ArkoAppStartFailureText() }
}

fn tear_down() {
    if catch_unwind(arko_app::hosted_desktop::stop).is_err() {
        log::error!("the app panicked while letting go of its windows and writers");
    }
    platform::release();
}
