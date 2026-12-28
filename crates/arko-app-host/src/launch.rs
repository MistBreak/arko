use std::path::PathBuf;

pub(crate) fn launch_args(
    engine_args: Option<Vec<String>>,
    process_args: impl IntoIterator<Item = std::ffi::OsString>,
) -> Vec<std::ffi::OsString> {
    match engine_args {
        Some(args) => args.into_iter().map(std::ffi::OsString::from).collect(),
        None => process_args.into_iter().collect(),
    }
}

pub(crate) fn adopt_upstream_engine_dir(
    config: &mut arko_app::cli::LaunchConfig,
    engine_dir: Option<&str>,
) {
    if config.scratch
        || config.data_dir_from_env
        || config.named_engine_dir.is_some()
        || config.kept_engine_dir.is_some()
    {
        return;
    }
    let Some(engine_dir) = engine_dir else {
        return;
    };
    let engine_path = std::path::Path::new(engine_dir);
    if arko_app::cli::same_folder(engine_path, &config.chromium_data_dir()) {
        return;
    }
    if let Some(parent) = config.data_dir.parent() {
        let upstream = parent.join("Ardia").join("User Data");
        if arko_app::cli::same_folder(engine_path, &upstream) {
            config.kept_engine_dir = Some(engine_path.to_path_buf());
        }
    }
}

pub(crate) fn shared_profile(
    config: &arko_app::cli::LaunchConfig,
    engine_dir: Option<&str>,
) -> anyhow::Result<Option<PathBuf>> {
    let Some(engine_dir) = engine_dir else {
        return Ok(None);
    };
    let expected = config.chromium_data_dir();
    anyhow::ensure!(
        arko_app::cli::same_folder(std::path::Path::new(engine_dir), &expected),
        "the engine keeps its profile in {engine_dir} but the app expects {}; start both on the same folder",
        expected.display()
    );
    Ok(Some(expected))
}

pub(crate) fn crash_profile(
    windows: bool,
    profile: Option<PathBuf>,
    engine_keeps_crashes_in_profile: bool,
) -> Option<PathBuf> {
    profile.filter(|_| !windows || engine_keeps_crashes_in_profile)
}

#[cfg(test)]
mod tests {
    use std::ffi::OsString;

    use arko_app::cli::{CliOutcome, parse};

    use super::{adopt_upstream_engine_dir, crash_profile, launch_args, shared_profile};

    #[test]
    fn without_the_engines_launch_arguments_the_process_arguments_count() {
        let process = vec![OsString::from("arko"), OsString::from("--enable-logging")];
        assert_eq!(launch_args(None, process.clone()), process);
        assert_eq!(
            launch_args(
                Some(vec!["chrome".to_owned(), "https://example.com/".to_owned()]),
                process
            ),
            vec![
                OsString::from("chrome"),
                OsString::from("https://example.com/")
            ]
        );
    }

    #[test]
    fn windows_crashes_are_read_only_from_an_engine_that_keeps_every_launchs_dumps_apart() {
        let profile = || Some(std::path::PathBuf::from("/scratch/Chromium"));
        assert_eq!(crash_profile(true, profile(), false), None);
        assert_eq!(crash_profile(true, profile(), true), profile());
        assert_eq!(crash_profile(false, profile(), false), profile());
        assert_eq!(crash_profile(true, None, true), None);
    }

    #[test]
    fn a_reported_profile_must_match_on_both_installed_and_scratch_launches() {
        let temp = tempfile::tempdir().unwrap();
        let other = temp.path().join("engine-profile");
        std::fs::create_dir(&other).unwrap();
        let switch = format!("--user-data-dir={}", other.display());
        let home = temp.path().to_str().unwrap();
        for scratch in [false, true] {
            let mut args = vec![OsString::from("arko"), OsString::from(&switch)];
            if scratch {
                args.extend([
                    OsString::from("--data-dir"),
                    temp.path().join("scratch").into(),
                ]);
            }
            let CliOutcome::Run(config) =
                parse(args, &|name| (name == "HOME").then(|| home.to_owned()))
            else {
                panic!("the hosted launch arguments must parse");
            };
            assert_eq!(config.scratch, scratch);
            assert!(config.switches.contains(&switch));
            assert!(shared_profile(&config, other.to_str()).is_err());
            let expected = config.chromium_data_dir();
            assert_ne!(expected, other);
            assert_eq!(
                shared_profile(&config, expected.to_str()).unwrap(),
                Some(expected),
                "the profile is the engine's own, never the one --user-data-dir names"
            );
            assert_eq!(shared_profile(&config, None).unwrap(), None);
        }
    }

    #[test]
    fn upstream_windows_engine_profile_is_adopted_only_for_standard_installed_launches() {
        let temp = tempfile::tempdir().unwrap();
        let local = temp.path().join("Local");
        let upstream = local.join("Ardia").join("User Data");
        let other = local.join("Other").join("User Data");
        std::fs::create_dir_all(&upstream).unwrap();
        std::fs::create_dir_all(&other).unwrap();
        let CliOutcome::Run(mut config) = parse(
            vec![OsString::from("arko")],
            &|name| (name == "LOCALAPPDATA").then(|| local.to_string_lossy().into_owned()),
        ) else {
            panic!("installed launch must parse");
        };
        config.data_dir = local.join("Arko");
        config.scratch = false;
        config.data_dir_from_env = false;
        config.named_engine_dir = None;
        config.kept_engine_dir = None;
        adopt_upstream_engine_dir(&mut config, other.to_str());
        assert!(config.kept_engine_dir.is_none());
        assert!(shared_profile(&config, other.to_str()).is_err());
        adopt_upstream_engine_dir(&mut config, upstream.to_str());
        assert_eq!(config.kept_engine_dir.as_deref(), Some(upstream.as_path()));
        assert!(shared_profile(&config, upstream.to_str()).is_ok());
    }
}
