use std::collections::{HashMap, HashSet};
use std::path::Path;

use arko_state::ids::ProfileId;
use arko_state::persistence::Limits;
use arko_state::persistence::session::{SESSION, SessionData, parse_saved_session};

use crate::import_readers::{ImportedTab, confirmed_absent, is_web_url, read_bounded_within};

type TabsByProfile = HashMap<String, Vec<ImportedTab>>;

pub(super) fn has_session(chromium_root: &Path) -> bool {
    chromium_root
        .parent()
        .is_some_and(|root| root.join(SESSION).is_file())
}

pub(crate) fn read_tabs(chromium_root: &Path) -> Result<Option<TabsByProfile>, String> {
    let Some(root) = chromium_root.parent() else {
        return Ok(None);
    };
    let file = root.join(SESSION);
    if confirmed_absent(&file) {
        return Ok(None);
    }
    read_bounded_within(&file, root, Limits::SESSION.max_bytes as u64)
        .and_then(|data| parse_saved_session(&data).ok())
        .map(|session| Some(session_tabs(session)))
        .ok_or_else(|| "Ardia's saved tabs couldn't be read".to_owned())
}

fn session_tabs(session: SessionData) -> TabsByProfile {
    let profile_folders: HashMap<_, _> = session
        .profiles
        .values()
        .map(|profile| {
            (
                profile.id.clone(),
                crate::reconcile::chromium_profile_folder(&profile.engine_profile()),
            )
        })
        .collect();
    let default = ProfileId::default_profile();
    let mut profiles = HashMap::<String, Vec<ImportedTab>>::new();
    let mut seen = HashSet::new();
    for (index, (id, window)) in session.windows.iter().enumerate() {
        for tab_id in &window.tab_ids {
            let Some(tab) = session.tabs.get(tab_id).filter(|tab| &tab.window_id == id) else {
                continue;
            };
            let folder = match profile_folders.get(&tab.profile_id) {
                Some(folder) => folder.as_str(),
                None if tab.profile_id == default => "Default",
                None => continue,
            };
            let url = tab.pinned_url.as_deref().unwrap_or(&tab.url);
            if !is_web_url(url) || !seen.insert(tab_id) {
                continue;
            }
            profiles
                .entry(folder.to_owned())
                .or_default()
                .push(ImportedTab {
                    url: url.to_owned(),
                    title: tab.title.clone(),
                    custom_title: tab.custom_title.clone(),
                    pinned: tab.is_pinned(),
                    window_index: index,
                    active: window.active_tab_ids.get(&tab.profile_id) == Some(tab_id),
                    last_active: Some(tab.last_active_at as f64),
                    ..ImportedTab::default()
                });
        }
    }
    profiles
}
