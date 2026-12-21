#[cfg(test)]
#[path = "launch.rs"]
mod launch;

use arko_engine::engine_api::ArkoEngineApi;

pub(crate) fn remember_wide_failure(_: &str) {}

pub(crate) unsafe fn start(_: *const ArkoEngineApi) -> anyhow::Result<()> {
    anyhow::bail!(
        "the app library runs inside the Linux and Windows engines; macOS starts from the arko binary"
    )
}

pub(crate) fn release() {}
