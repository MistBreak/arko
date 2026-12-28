#[cfg(windows)]
pub const ARKO_APP_LIBRARY_NAME: &str = "ArkoApp.dll";
#[cfg(not(windows))]
pub const ARKO_APP_LIBRARY_NAME: &str = "libarko_app.so";
