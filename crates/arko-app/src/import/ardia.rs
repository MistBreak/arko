use std::collections::{HashMap, HashSet, VecDeque};
use std::path::Path;

use arko_state::groups::TabGroup;
use arko_state::ids::{DEFAULT_PROFILE_ID, ProfileId, TabId};
use arko_state::model::TabPin;
use arko_state::persistence::Limits;
use arko_state::persistence::session::{SESSION, SessionData, parse_saved_session};
use arko_ui::host_data::ImportBrowserProfile;

use crate::import_readers::{confirmed_absent, is_web_url, read_bounded_within};
use crate::import_run::IncomingTab;

#[derive(Default)]
pub struct Sidebar {
    pub(crate) windows: Vec<SidebarWindow>,
}

#[derive(Default)]
pub(crate) struct SidebarWindow {
    pub tabs: Vec<(TabId, IncomingTab)>,
    pub groups: Vec<TabGroup>,
    pub active: Option<TabId>,
}

impl Sidebar {
    pub(crate) fn urls(&self) -> impl Iterator<Item = String> + '_ {
        self.windows
            .iter()
            .flat_map(|window| window.tabs.iter().map(|(_, tab)| tab.url.clone()))
    }
}

type SidebarsByProfile = HashMap<String, Sidebar>;

fn read_session(chromium_root: &Path) -> Result<Option<SessionData>, String> {
    let Some(root) = chromium_root.parent() else {
        return Ok(None);
    };
    let file = root.join(SESSION);
    if confirmed_absent(&file) {
        return Ok(None);
    }
    read_bounded_within(&file, root, Limits::SESSION.max_bytes as u64)
        .and_then(|data| parse_saved_session(&data).ok())
        .map(Some)
        .ok_or_else(|| "Ardia's saved tabs couldn't be read".to_owned())
}

pub(super) fn profiles(
    root: &Path,
    chromium: Vec<ImportBrowserProfile>,
) -> Vec<ImportBrowserProfile> {
    let Ok(Some(session)) = read_session(root) else {
        return chromium;
    };
    let default = session
        .focused_window_id
        .as_ref()
        .and_then(|id| session.windows.get(id))
        .map(|window| &window.profile_id)
        .or(session.last_profile_id.as_ref())
        .map_or(DEFAULT_PROFILE_ID, |id| id.as_str());
    let by_folder: HashMap<_, _> = chromium
        .iter()
        .map(|profile| (profile.id.as_str(), profile))
        .collect();
    let mut seen = HashSet::new();
    let mut native: Vec<_> = session
        .profile_order
        .iter()
        .chain(session.profiles.keys())
        .filter(|id| seen.insert(*id))
        .filter_map(|id| {
            let profile = session.profiles.get(id)?;
            let folder = crate::reconcile::chromium_profile_folder(&profile.engine_profile());
            let mut listed = (*by_folder.get(folder.as_str())?).clone();
            listed.id = id.to_string();
            listed.name = profile.name.clone();
            listed.is_default = id.as_str() == default;
            Some(listed)
        })
        .collect();
    if native.is_empty() {
        native = chromium;
    }
    for profile in &mut native {
        if !profile.kinds.iter().any(|kind| kind == "tabs") {
            profile.kinds.push("tabs".into());
        }
        profile.tabs_need_key = false;
    }
    native.sort_by_key(|profile| !profile.is_default);
    native
}

pub(crate) fn read_sidebars(chromium_root: &Path) -> Result<Option<SidebarsByProfile>, String> {
    Ok(read_session(chromium_root)?.map(session_sidebars))
}

fn session_sidebars(session: SessionData) -> SidebarsByProfile {
    let key = |profile: &ProfileId| {
        if session.profiles.contains_key(profile) {
            Some(profile.to_string())
        } else if session.profiles.is_empty() && profile.as_str() == DEFAULT_PROFILE_ID {
            Some("Default".into())
        } else {
            None
        }
    };
    let mut profiles = SidebarsByProfile::new();
    let mut groups = HashMap::<_, Vec<TabGroup>>::new();
    let mut pinned = HashSet::new();
    let mut roots = VecDeque::new();
    let mut children = HashMap::<_, Vec<_>>::new();
    for group in session.groups.values() {
        let parent = group
            .parent_id
            .as_ref()
            .and_then(|id| session.groups.get(id));
        if let Some(parent) =
            parent.filter(|p| p.window_id == group.window_id && p.profile_id == group.profile_id)
        {
            children.entry(&parent.id).or_default().push(group);
        } else {
            roots.push_back((group, 0));
        }
    }
    while let Some((group, depth)) = roots.pop_front() {
        if let Some(children) = children.remove(&group.id) {
            roots.extend(children.into_iter().map(|child| (child, depth + 1)));
        }
        if depth > arko_state::groups::MAX_GROUP_DEPTH {
            continue;
        }
        let mut group = group.clone();
        group.tab_ids.retain(|id| {
            session.tabs.get(id).is_some_and(|tab| {
                tab.window_id == group.window_id
                    && tab.profile_id == group.profile_id
                    && tab.pin.as_ref().is_none_or(TabPin::is_row)
            })
        });
        if group.pinned {
            pinned.extend(group.tab_ids.iter().cloned());
        }
        groups
            .entry((group.window_id.clone(), group.profile_id.clone()))
            .or_default()
            .push(group);
    }
    let mut seen = HashSet::new();
    for (id, window) in &session.windows {
        let mut windows = HashMap::<_, SidebarWindow>::new();
        for tab_id in &window.tab_ids {
            let Some(tab) = session.tabs.get(tab_id).filter(|tab| &tab.window_id == id) else {
                continue;
            };
            let url = tab.pin_home();
            if !is_web_url(url) || !seen.insert(tab_id) {
                continue;
            }
            let mut pin = tab
                .pin
                .clone()
                .or_else(|| pinned.contains(tab_id).then_some(TabPin::Row));
            if let Some(TabPin::Tile {
                folder: Some(folder),
            }) = &mut pin
            {
                folder.id = format!("ardia-{}", folder.id);
            }
            windows.entry(&tab.profile_id).or_default().tabs.push((
                tab_id.clone(),
                IncomingTab {
                    url: url.to_owned(),
                    title: tab.title.clone(),
                    custom_title: tab.custom_title.clone(),
                    pin,
                    split_id: None,
                },
            ));
        }
        for (owner, mut imported) in windows {
            if let Some(key) = key(owner) {
                imported.groups = groups
                    .remove(&(id.clone(), owner.clone()))
                    .unwrap_or_default();
                imported.active = window.active_tab_ids.get(owner).cloned();
                profiles.entry(key).or_default().windows.push(imported);
            }
        }
    }
    profiles
}
