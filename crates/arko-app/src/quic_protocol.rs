use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

use serde_json::Value;

use crate::coordinator::AppCoordinator;

const MARKER: &str = "disable-quic";
const KEY: &str = "quicProtocol";
static WARNED_UNKEPT: AtomicBool = AtomicBool::new(false);

fn chosen(data_dir: &Path, config_dir: &Path) -> bool {
    crate::plugins::folders::config_file_settings(config_dir)
        .get(KEY)
        .and_then(Value::as_bool)
        .unwrap_or_else(|| !data_dir.join(MARKER).is_file())
}

pub(crate) fn disabled_at_launch(data_dir: &Path, scratch: bool) -> bool {
    let config_dir = crate::plugins::folders::config_dir_for(data_dir, scratch);
    !chosen(data_dir, &config_dir)
}

fn remember(data_dir: &Path, enabled: bool) -> std::io::Result<bool> {
    let marker = data_dir.join(MARKER);
    let disabled_now = match marker.metadata() {
        Ok(metadata) => metadata.is_file(),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
        Err(error) => return Err(error),
    };
    let want_disabled = !enabled;
    if disabled_now == want_disabled {
        return Ok(false);
    }
    if want_disabled {
        std::fs::write(&marker, b"")?;
    } else {
        std::fs::remove_file(&marker)?;
    }
    Ok(true)
}

impl AppCoordinator {
    pub(crate) fn apply_quic_protocol(&self, enabled: bool) {
        let Some(dir) = self.config.data_dir.as_deref() else {
            return;
        };
        if self.bridge.lock().quic_protocol_kept == Some(enabled) {
            return;
        }
        let state = if enabled { "on" } else { "off" };
        match remember(dir, enabled) {
            Ok(changed) => {
                self.bridge.lock().quic_protocol_kept = Some(enabled);
                if changed {
                    log::info!("QUIC protocol is {state} from the next launch");
                }
            }
            Err(problem) if !WARNED_UNKEPT.swap(true, Ordering::Relaxed) => {
                log::warn!("QUIC protocol couldn't be kept {state} for the next launch: {problem}")
            }
            Err(_) => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_choice_is_kept_beside_the_data_and_read_back_at_launch() {
        let dir = tempfile::tempdir().expect("a folder");
        let config = dir.path().join("config");
        assert!(chosen(dir.path(), &config));
        assert!(!remember(dir.path(), true).expect("already on"));
        assert!(remember(dir.path(), false).expect("disabled"));
        assert!(dir.path().join(MARKER).is_file());
        assert!(!chosen(dir.path(), &config));
        assert!(!remember(dir.path(), false).expect("still off"));
        assert!(remember(dir.path(), true).expect("enabled"));
        assert!(!dir.path().join(MARKER).exists());
        assert!(chosen(dir.path(), &config));
    }

    #[test]
    fn a_config_file_edited_while_arko_was_closed_reaches_the_very_next_launch() {
        let dir = tempfile::tempdir().expect("a folder");
        let config = dir.path().join("config");
        std::fs::create_dir(&config).expect("a config folder");
        let write = |text: &str| std::fs::write(config.join("config.json"), text).expect("written");
        write(r#"{"settings":{"quicProtocol":false}}"#);
        assert!(!chosen(dir.path(), &config));
        remember(dir.path(), false).expect("kept");
        write(r#"{"settings":{"quicProtocol":true}}"#);
        assert!(chosen(dir.path(), &config));
        write("not json");
        assert!(!chosen(dir.path(), &config));
    }

    #[test]
    fn turning_quic_off_reaches_the_next_engine_launch() {
        let dir = tempfile::tempdir().expect("scratch");
        let data = dir.path().to_str().expect("utf8").to_owned();
        let launch = || {
            let env = |name: &str| (name == "ARKO_DATA_DIR").then(|| data.clone());
            match crate::cli::parse(["arko"].map(std::ffi::OsString::from), &env) {
                crate::cli::CliOutcome::Run(config) => config.launch_options().to_args(),
                crate::cli::CliOutcome::Exit { message, .. } => panic!("no launch: {message}"),
            }
        };
        let disabled = |args: &[String]| {
            args.iter()
                .any(|arg| arg == arko_engine::launch::DISABLE_QUIC_SWITCH)
        };
        assert!(!disabled(&launch()));
        remember(dir.path(), false).expect("kept");
        assert!(disabled(&launch()));
        remember(dir.path(), true).expect("dropped");
        assert!(!disabled(&launch()));
    }

    #[test]
    fn turning_the_setting_off_here_or_by_sync_keeps_it_for_the_next_launch() {
        let dir = tempfile::tempdir().expect("a folder");
        let store = std::sync::Arc::new(crate::test_fixtures::fresh_store(
            arko_state::ids::IdGen::with_launch("quic-protocol"),
        ));
        let engine: std::sync::Arc<dyn arko_engine::BrowserEngine> =
            std::sync::Arc::new(arko_engine::MockBrowserEngine::started());
        let app = AppCoordinator::new(
            store,
            engine,
            crate::CoordinatorConfig {
                data_dir: Some(dir.path().to_path_buf()),
                ..crate::CoordinatorConfig::default()
            },
        );
        app.start();
        app.pump();
        let config = dir.path().join("config");
        assert!(chosen(dir.path(), &config));
        let set = |on: bool, from_sync: bool| {
            app.dispatch_action(arko_state::Action::UpdateSettings {
                patch: arko_state::settings::SettingsPatch::new().set(KEY, on),
                from_sync,
            })
            .expect("the setting changes");
            app.pump();
        };
        set(false, false);
        assert!(!chosen(dir.path(), &config));
        assert!(dir.path().join(MARKER).is_file());
        set(true, true);
        assert!(chosen(dir.path(), &config));
        assert!(!dir.path().join(MARKER).exists());
    }

    #[test]
    fn the_setting_is_on_by_default_synced_and_a_config_file_key() {
        let settings = arko_state::settings::Settings::default();
        assert!(settings.quic_protocol);
        let info = arko_state::settings::SETTINGS
            .iter()
            .find(|info| info.key == KEY)
            .expect("listed");
        assert!(info.synced);
        assert!(info.config_file);
        assert!(crate::plugins::defaults::CONFIG_SETTING_KEYS.contains(&KEY));
    }
}
