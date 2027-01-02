use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

use parking_lot::{Condvar, Mutex};
use serde_json::Value;

use crate::coordinator::AppCoordinator;
use crate::quit_stops::Stops;

pub(crate) const UPSTREAM_CONTROL_FILE: &str = "ArdiaControl.json";
pub(crate) const CONTROL_FILE: &str = "ArkoControl.json";
#[cfg(unix)]
const MAX_CONTROL_FILE_BYTES: u64 = 64 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
enum Desired {
    Sync {
        source: PathBuf,
        port: i64,
        generation: i64,
    },
    Remove {
        source: PathBuf,
    },
}

#[derive(Default)]
struct State {
    desired: Option<Desired>,
    pending: bool,
    worker: bool,
    closed: bool,
}

#[derive(Default)]
pub struct ControlFileMirror {
    state: Arc<(Mutex<State>, Condvar)>,
}

impl std::fmt::Debug for ControlFileMirror {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ControlFileMirror").finish_non_exhaustive()
    }
}

fn whole(value: Option<&Value>) -> Option<i64> {
    let number = value?.as_f64()?;
    (number.is_finite() && number == number.trunc() && number.abs() < 1e15).then_some(number as i64)
}

fn desired_for(status: &Value) -> Option<Desired> {
    let file = status.get("file").and_then(Value::as_str)?;
    let source = Path::new(file);
    if !source.is_absolute()
        || source.file_name().and_then(|n| n.to_str()) != Some(UPSTREAM_CONTROL_FILE)
    {
        return None;
    }
    let state = status.get("state").and_then(Value::as_str).unwrap_or("off");
    if state == "on" {
        let port = whole(status.get("port")).filter(|p| (1..=65535).contains(p))?;
        let generation = whole(status.get("generation")).filter(|g| *g > 0)?;
        Some(Desired::Sync {
            source: source.to_path_buf(),
            port,
            generation,
        })
    } else if matches!(state, "off" | "external" | super::NO_ANSWER_STATE) {
        Some(Desired::Remove {
            source: source.to_path_buf(),
        })
    } else {
        None
    }
}

impl ControlFileMirror {
    pub(crate) fn update(&self, status: &Value) {
        let Some(desired) = desired_for(status) else {
            return;
        };
        self.enqueue(desired);
    }

    pub(crate) fn remove_in(&self, chromium_dir: PathBuf) {
        self.enqueue(Desired::Remove {
            source: chromium_dir.join(UPSTREAM_CONTROL_FILE),
        });
    }

    fn enqueue(&self, desired: Desired) {
        let start_worker = {
            let (lock, _) = &*self.state;
            let mut state = lock.lock();
            if state.closed {
                return;
            }
            state.desired = Some(desired);
            state.pending = true;
            if state.worker {
                false
            } else {
                state.worker = true;
                true
            }
        };
        if !start_worker {
            return;
        }
        let shared = Arc::clone(&self.state);
        let started = crate::counted::utility_under(
            "control-file-mirror",
            crate::counted::token(),
            move || {
                run_worker(&shared);
            },
        );
        if let Err(problem) = started {
            let (lock, wake) = &*self.state;
            let mut state = lock.lock();
            state.worker = false;
            wake.notify_all();
            log::warn!("control: couldn't start the control file mirror worker: {problem}");
        }
    }

    pub(crate) fn stop_by(&self, chromium_dir: Option<PathBuf>, deadline: Instant) -> bool {
        let remove_source = {
            let (lock, _) = &*self.state;
            let mut state = lock.lock();
            state.closed = true;
            let existing = match &state.desired {
                Some(Desired::Sync { source, .. } | Desired::Remove { source }) => {
                    Some(source.clone())
                }
                None => chromium_dir.map(|dir| dir.join(UPSTREAM_CONTROL_FILE)),
            };
            if let Some(source) = existing.clone() {
                state.desired = Some(Desired::Remove { source });
                state.pending = true;
            }
            (!state.worker).then_some(existing).flatten()
        };
        let shared = Arc::clone(&self.state);
        let mut stops = Stops::new();
        stops.stop_on_a_thread("arko-control-mirror-stop", move || {
            if let Some(source) = remove_source {
                apply(&Desired::Remove { source });
            }
            let (lock, wake) = &*shared;
            let mut state = lock.lock();
            while state.worker {
                if wake.wait_until(&mut state, deadline).timed_out() {
                    return false;
                }
            }
            true
        });
        stops.ended_by(deadline)
    }

    #[cfg(test)]
    pub(crate) fn wait_idle(&self, timeout: std::time::Duration) -> bool {
        let deadline = Instant::now() + timeout;
        let (lock, wake) = &*self.state;
        let mut state = lock.lock();
        while state.worker || state.pending {
            if wake.wait_until(&mut state, deadline).timed_out() {
                return false;
            }
        }
        true
    }
}

fn run_worker(shared: &(Mutex<State>, Condvar)) {
    let (lock, wake) = shared;
    loop {
        let next = {
            let mut state = lock.lock();
            if !state.pending {
                state.worker = false;
                wake.notify_all();
                return;
            }
            state.pending = false;
            state.desired.clone()
        };
        if let Some(desired) = next {
            apply(&desired);
        }
    }
}

fn apply(desired: &Desired) {
    #[cfg(unix)]
    unix::apply(desired);
    #[cfg(not(unix))]
    let _ = desired;
}

#[cfg(unix)]
mod unix {
    use std::io::{Read, Write};
    use std::os::unix::fs::MetadataExt;
    use std::path::Path;

    use arko_fs::atomic;
    use serde_json::Value;
    use zeroize::Zeroizing;

    use super::{CONTROL_FILE, Desired, MAX_CONTROL_FILE_BYTES, whole};

    pub(super) fn apply(desired: &Desired) {
        match desired {
            Desired::Sync {
                source,
                port,
                generation,
            } => sync_file(source, *port, *generation),
            Desired::Remove { source } => remove_file(source),
        }
    }

    fn sync_file(source: &Path, expected_port: i64, expected_generation: i64) {
        let Some(parent) = source.parent() else {
            return;
        };
        let Some(source_name) = source.file_name() else {
            return;
        };
        let Ok(dir) = atomic::open_dir_no_follow(parent) else {
            return;
        };
        let me = unsafe { libc::geteuid() };
        let Ok(dir_stat) = atomic::fstat(&dir) else {
            return;
        };
        if !atomic::is_dir(&dir_stat) || dir_stat.st_uid != me || dir_stat.st_mode & 0o022 != 0 {
            return;
        }
        let Ok(file) = atomic::open_file_at(&dir, source_name) else {
            return;
        };
        let Ok(meta) = file.metadata() else {
            return;
        };
        if !meta.is_file()
            || meta.uid() != me
            || meta.mode() & 0o077 != 0
            || meta.len() == 0
            || meta.len() > MAX_CONTROL_FILE_BYTES
        {
            return;
        }
        let mut bytes = Zeroizing::new(Vec::new());
        if file
            .take(MAX_CONTROL_FILE_BYTES + 1)
            .read_to_end(&mut bytes)
            .is_err()
            || bytes.len() as u64 > MAX_CONTROL_FILE_BYTES
        {
            return;
        }
        let Ok(doc) = serde_json::from_slice::<Value>(&bytes) else {
            return;
        };
        let pid = i64::from(std::process::id());
        if whole(doc.get("port")) != Some(expected_port)
            || whole(doc.get("generation")) != Some(expected_generation)
            || whole(doc.get("pid")) != Some(pid)
        {
            return;
        }
        let Some(token) = doc.get("token").and_then(Value::as_str) else {
            return;
        };
        if !crate::control_methods::is_token(token) {
            return;
        }
        let temp = format!(
            ".{CONTROL_FILE}.{}.{expected_generation}",
            std::process::id()
        );
        let _ = atomic::unlink_at(&dir, &temp);
        let Ok(fd) = atomic::create_file_excl_at(&dir, &temp, 0o600) else {
            return;
        };
        if atomic::fchmod(&fd, 0o600).is_err() {
            drop(fd);
            let _ = atomic::unlink_at(&dir, &temp);
            return;
        }
        let mut out = std::fs::File::from(fd);
        if out.write_all(&bytes).is_err() || out.sync_all().is_err() {
            drop(out);
            let _ = atomic::unlink_at(&dir, &temp);
            return;
        }
        drop(out);
        if atomic::rename_at(&dir, &temp, &dir, CONTROL_FILE).is_err() {
            let _ = atomic::unlink_at(&dir, &temp);
        }
    }

    fn remove_file(source: &Path) {
        let Some(parent) = source.parent() else {
            return;
        };
        let Ok(dir) = atomic::open_dir_no_follow(parent) else {
            return;
        };
        let me = unsafe { libc::geteuid() };
        let Ok(dir_stat) = atomic::fstat(&dir) else {
            return;
        };
        if !atomic::is_dir(&dir_stat) || dir_stat.st_uid != me {
            return;
        }
        if let Ok(stat) = atomic::fstat_at(&dir, CONTROL_FILE)
            && atomic::is_regular(&stat)
            && stat.st_uid == me
        {
            let _ = atomic::unlink_at(&dir, CONTROL_FILE);
        }
    }
}

impl AppCoordinator {
    pub(crate) fn mirror_control_file(&self, status: &Value) {
        self.bridge.lock().program_control.mirror.update(status);
    }

    pub(crate) fn scrub_stale_control_file_mirror(&self, chromium_dir: PathBuf) {
        self.bridge
            .lock()
            .program_control
            .mirror
            .remove_in(chromium_dir);
    }

    pub(crate) fn stop_control_file_mirror_by(&self, deadline: Instant) -> bool {
        let chromium_dir = self
            .config()
            .data_dir
            .as_ref()
            .map(|dir| dir.join("Chromium"));
        let mirror = Arc::clone(&self.bridge.lock().program_control.mirror);
        mirror.stop_by(chromium_dir, deadline)
    }
}

#[cfg(all(test, unix))]
mod tests {
    use std::os::unix::fs::{MetadataExt, PermissionsExt};
    use std::time::Duration;

    use serde_json::{Value, json};

    use super::{CONTROL_FILE, ControlFileMirror, UPSTREAM_CONTROL_FILE};

    fn write_private(path: &std::path::Path, value: &Value) {
        std::fs::write(path, value.to_string()).expect("write");
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600)).expect("chmod");
    }

    #[test]
    fn mirrors_upstream_control_file_with_private_mode_and_cleans_up_on_stop_or_stale_pid() {
        let dir = tempfile::tempdir().expect("dir");
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700))
            .expect("private dir");
        let upstream = dir.path().join(UPSTREAM_CONTROL_FILE);
        let mirrored = dir.path().join(CONTROL_FILE);
        let token = "t".repeat(40);
        let payload = json!({
            "browser": "/devtools/browser/e15988a2-1b30-4eac-8b67-74ca89cbf3f5",
            "generation": 2,
            "pid": std::process::id(),
            "port": 64313,
            "token": token,
        });
        write_private(&upstream, &payload);

        let mirror = ControlFileMirror::default();
        let file_str = upstream.to_string_lossy().into_owned();
        mirror.update(&json!({
            "state": "on",
            "port": 64313,
            "generation": 2,
            "file": file_str,
            "connections": 0,
        }));
        assert!(mirror.wait_idle(Duration::from_secs(5)));
        assert!(mirrored.is_file());
        let meta = mirrored.metadata().expect("mirrored meta");
        assert_eq!(meta.mode() & 0o777, 0o600);
        let read: Value =
            serde_json::from_str(&std::fs::read_to_string(&mirrored).expect("read")).expect("json");
        assert_eq!(read, payload);

        let wrong_pid = json!({
            "browser": "/devtools/browser/other",
            "generation": 3,
            "pid": 1,
            "port": 64314,
            "token": "x".repeat(40),
        });
        write_private(&upstream, &wrong_pid);
        mirror.update(&json!({
            "state": "on",
            "port": 64314,
            "generation": 3,
            "file": upstream.to_string_lossy(),
            "connections": 0,
        }));
        assert!(mirror.wait_idle(Duration::from_secs(5)));
        let kept: Value =
            serde_json::from_str(&std::fs::read_to_string(&mirrored).expect("read")).expect("json");
        assert_eq!(kept, payload);

        mirror.update(&json!({
            "state": "off",
            "generation": 3,
            "file": upstream.to_string_lossy(),
            "connections": 0,
        }));
        assert!(mirror.wait_idle(Duration::from_secs(5)));
        assert!(!mirrored.exists());

        write_private(&mirrored, &payload);
        mirror.remove_in(dir.path().to_path_buf());
        assert!(mirror.wait_idle(Duration::from_secs(5)));
        assert!(!mirrored.exists());
    }

    #[test]
    fn refuses_symlinked_target_when_removing_or_mirroring() {
        let dir = tempfile::tempdir().expect("dir");
        let outside = tempfile::tempdir().expect("outside");
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700))
            .expect("private dir");
        let victim = outside.path().join("victim.json");
        std::fs::write(&victim, "{}").expect("victim");
        let mirrored = dir.path().join(CONTROL_FILE);
        std::os::unix::fs::symlink(&victim, &mirrored).expect("symlink");

        let mirror = ControlFileMirror::default();
        mirror.remove_in(dir.path().to_path_buf());
        assert!(mirror.wait_idle(Duration::from_secs(5)));
        assert!(victim.exists());
        assert!(mirrored.is_symlink());
    }
}
