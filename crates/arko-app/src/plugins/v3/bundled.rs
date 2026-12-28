use std::collections::BTreeMap;
use std::path::Path;
use std::sync::Arc;

use arko_shell::MemorySource;
use sha2::{Digest, Sha256};

use super::discovery::{Found, Source};
use super::manifest;
use crate::fs_modes::{KEEPS_EXECUTE_BITS, mode_of, pinned_executable};
use crate::plugins::official::{Limits, sha256_file};
use crate::plugins::os_fs::{is_real_folder, is_reparse};

const ID: &str = "arko-chat";
const PAYLOAD: &str = "1a3d87bebce1e8ce712a46ff1eab0386768c1ef4aa0c3e8eaf125213bd60d3a4";

struct BundledPin {
    payload: String,
    files: BTreeMap<String, String>,
}

impl BundledPin {
    fn matches(&self, name: &str, bytes: &[u8]) -> bool {
        let Some(expected) = self.files.get(name) else {
            return false;
        };
        let actual: String = Sha256::digest(bytes)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        actual == *expected
    }
}

fn ignored_os_metadata(leaf: &str) -> bool {
    leaf == ".DS_Store" || leaf.starts_with("._")
}

fn portable_bundled_piece(piece: &str) -> bool {
    !piece.is_empty()
        && piece != "."
        && piece != ".."
        && !piece.starts_with('.')
        && !piece.ends_with([' ', '.'])
        && !piece.contains(['/', '\\', ':', '\0'])
        && !piece.chars().any(char::is_control)
}

fn digest_bundled_lines(mut lines: Vec<(String, String)>) -> String {
    lines.sort_by(|left, right| left.0.cmp(&right.0));
    let mut hasher = Sha256::new();
    for (_, line) in lines {
        hasher.update(line.as_bytes());
    }
    hasher
        .finalize()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

fn bundled_tree_pinned(root: &Path) -> Option<BundledPin> {
    if !is_real_folder(root) {
        return None;
    }
    let limits = Limits::default();
    let mut remaining = limits.expanded;
    let mut lines = Vec::new();
    let mut files = BTreeMap::new();
    let mut pending = vec![String::new()];
    while let Some(relative) = pending.pop() {
        for entry in std::fs::read_dir(root.join(&relative)).ok()? {
            let entry = entry.ok()?;
            let file_name = entry.file_name();
            let leaf = file_name.to_str()?;
            if ignored_os_metadata(leaf) {
                continue;
            }
            let name = if relative.is_empty() {
                leaf.to_owned()
            } else {
                format!("{relative}/{leaf}")
            };
            let path = root.join(&name);
            let meta = std::fs::symlink_metadata(&path).ok()?;
            if is_reparse(&meta) || lines.len() >= limits.entries || !portable_bundled_piece(leaf) {
                return None;
            }
            if meta.is_dir() {
                lines.push((name.clone(), format!("d {name}\n")));
                pending.push(name);
            } else if meta.is_file() {
                remaining = remaining.checked_sub(meta.len())?;
                let digest = sha256_file(&path)?;
                let executable = pinned_executable(u64::from(mode_of(&meta)), KEEPS_EXECUTE_BITS);
                let mode = if executable { "755" } else { "644" };
                lines.push((name.clone(), format!("f {mode} {digest} {name}\n")));
                files.insert(name, digest);
            } else {
                return None;
            }
        }
    }
    Some(BundledPin {
        payload: digest_bundled_lines(lines),
        files,
    })
}

pub(super) struct Bundled {
    pub found: Found,
    pub modules: Arc<MemorySource>,
}

impl Bundled {
    pub fn packaged() -> Option<Self> {
        let exe = std::env::current_exe().ok()?;
        let bin = exe.parent()?;
        let dir = if bin.ends_with("Contents/MacOS") {
            bin.parent()?.join("Resources/Plugins").join(ID)
        } else {
            bin.join("Resources/Plugins").join(ID)
        };
        Self::load(&dir)
    }

    fn load(dir: &Path) -> Option<Self> {
        let pin = bundled_tree_pinned(dir)?;
        if pin.payload != PAYLOAD {
            return None;
        }
        let read = |name: &str| {
            let text =
                crate::plugins::folders::read_regular_capped(&dir.join(name), 1024 * 1024).ok()?;
            pin.matches(name, text.as_bytes()).then_some(text)
        };
        let manifest = manifest::parse(&read("plugin.json")?).ok()?;
        if manifest.id != ID {
            return None;
        }
        let modules = MemorySource::new();
        for file in pin.files.keys() {
            if file.starts_with("src/") {
                modules.insert(file.clone(), read(file)?);
            }
        }
        Some(Self {
            found: Found {
                id: ID.to_owned(),
                dir: dir.to_owned(),
                source: Source::Bundled,
                manifest: Ok(manifest),
            },
            modules: Arc::new(modules),
        })
    }

    pub fn overlay(&self, found: &mut Vec<Found>) {
        found.retain(|entry| entry.id != self.found.id);
        found.push(self.found.clone());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::plugins::v3::grants::GrantBook;
    use arko_shell::ModuleSource;

    #[test]
    fn packaged_chat_supersedes_old_copies_and_respects_disable() {
        let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../extras/plugins/arko-chat");
        let temp = tempfile::tempdir().unwrap();
        let dir = temp.path().join(ID);
        std::fs::create_dir_all(dir.join("src")).unwrap();
        for file in [
            "plugin.json",
            "src/chat.ts",
            "src/panel.tsx",
            "src/pi.ts",
            "src/run.ts",
        ] {
            std::fs::copy(source.join(file), dir.join(file)).unwrap();
        }
        std::fs::write(dir.join("._plugin.json"), b"appledouble").unwrap();
        std::fs::write(dir.join(".DS_Store"), b"finder").unwrap();
        std::fs::write(dir.join("src/._panel.tsx"), b"appledouble").unwrap();
        let bundled = Bundled::load(&dir).unwrap();
        for file in ["src/chat.ts", "src/panel.tsx", "src/pi.ts", "src/run.ts"] {
            arko_shell::transpile::transpile(file, &bundled.modules.read(file).unwrap()).unwrap();
        }
        let mut old = bundled.found.clone();
        old.source = Source::Config;
        let mut found = vec![old];
        bundled.overlay(&mut found);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].source, Source::Bundled);
        let manifest = found[0].manifest.as_ref().unwrap();
        let mut book = GrantBook::load(temp.path());
        book.default_on(manifest);
        assert!(book.get(ID).unwrap().is_enabled());
        assert!(GrantBook::load(temp.path()).get(ID).is_none());
        book.turn_off(ID).unwrap();
        let mut reopened = GrantBook::load(temp.path());
        reopened.default_on(manifest);
        assert!(!reopened.get(ID).unwrap().is_enabled());
        reopened.turn_on_with_access(manifest).unwrap();
        assert!(reopened.get(ID).unwrap().is_enabled());
        assert!(GrantBook::load(temp.path()).get(ID).is_none());
        std::fs::write(dir.join("src/extra.ts"), "extra").unwrap();
        assert!(Bundled::load(&dir).is_none());
        std::fs::remove_file(dir.join("src/extra.ts")).unwrap();
        std::fs::write(dir.join("src/run.ts"), "changed").unwrap();
        assert!(Bundled::load(&dir).is_none());
        assert_ne!(bundled.modules.read("src/run.ts").unwrap(), "changed");
    }
}
