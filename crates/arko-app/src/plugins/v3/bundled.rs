use std::path::Path;
use std::sync::Arc;

use arko_shell::MemorySource;

use super::discovery::{Found, Source};
use super::manifest;
use crate::plugins::official::tree_pinned;

const ID: &str = "arko-chat";
const PAYLOAD: &str = "152786d708dccbb9cd81b6281266f47f738531442d4cd0d3854485c2af68a0dc";

pub(super) struct Bundled {
    pub found: Found,
    pub modules: Arc<MemorySource>,
}

impl Bundled {
    pub fn packaged() -> Option<Self> {
        let exe = std::env::current_exe().ok()?;
        let bin = exe.parent()?;
        if !bin.ends_with("Contents/MacOS") {
            return None;
        }
        Self::load(&bin.parent()?.join("Resources/Plugins").join(ID))
    }

    fn load(dir: &Path) -> Option<Self> {
        let pin = tree_pinned(dir)?;
        if pin.payload() != PAYLOAD {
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
        for (file, _) in pin.files() {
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
        for file in ["plugin.json", "src/chat.ts", "src/panel.tsx", "src/run.ts"] {
            std::fs::copy(source.join(file), dir.join(file)).unwrap();
        }
        let bundled = Bundled::load(&dir).unwrap();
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
        std::fs::write(dir.join("src/run.ts"), "changed").unwrap();
        assert!(Bundled::load(&dir).is_none());
        assert_ne!(bundled.modules.read("src/run.ts").unwrap(), "changed");
    }
}
