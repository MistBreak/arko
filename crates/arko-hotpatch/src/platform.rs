use std::process::ExitCode;

pub(super) fn run() -> ExitCode {
    eprintln!("arko-hotpatch: hot patching drives the macOS Arko.app; run it on a Mac");
    ExitCode::FAILURE
}
