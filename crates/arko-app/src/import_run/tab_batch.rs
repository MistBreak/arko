use arko_state::duplicate_tabs::{PageKey, same_page_key};

use super::*;

pub(super) fn existing_pages<'a>(
    state: &'a arko_state::BrowserState,
    profile: &ProfileId,
) -> (HashSet<PageKey<'a>>, HashSet<PageKey<'a>>) {
    let mut pinned: HashSet<PageKey<'_>> = HashSet::new();
    let mut open: HashSet<PageKey<'_>> = HashSet::new();
    let pinned_groups: HashSet<&arko_state::TabId> = state
        .groups
        .values()
        .filter(|g| g.pinned)
        .flat_map(|g| g.tab_ids.iter())
        .collect();
    for tab in state.tabs.values().filter(|t| &t.profile_id == profile) {
        if tab.pin.is_some() || pinned_groups.contains(&tab.id) {
            pinned.insert(same_page_key(&tab.url));
        } else {
            open.insert(same_page_key(&tab.url));
        }
    }
    (pinned, open)
}

impl AppCoordinator {
    pub(crate) fn import_tab_list(
        &self,
        profile: &ProfileId,
        tabs: &[IncomingTab],
        group: Option<&str>,
        pinned_group: bool,
    ) -> Vec<arko_state::TabId> {
        self.import_tab_list_after(profile, tabs, group, pinned_group, None)
    }

    pub(crate) fn import_tab_list_after(
        &self,
        profile: &ProfileId,
        tabs: &[IncomingTab],
        group: Option<&str>,
        pinned_group: bool,
        after: Option<&arko_state::TabId>,
    ) -> Vec<arko_state::TabId> {
        let usable = self.usable_import_tabs(profile, tabs, pinned_group);
        if usable.is_empty() {
            return Vec::new();
        }
        let Some(window) = self.import_window(profile) else {
            return Vec::new();
        };
        self.insert_import_tabs(
            profile,
            window,
            usable,
            group.map(|name| (name, pinned_group)),
            after,
            |_, _| Ok(()),
        )
        .into_iter()
        .map(|(_, id)| id)
        .collect()
    }

    pub(crate) fn usable_import_tabs<'a>(
        &self,
        profile: &ProfileId,
        tabs: &'a [IncomingTab],
        pinned_group: bool,
    ) -> Vec<(usize, &'a IncomingTab, bool)> {
        let state = self.store.snapshot();
        let (mut pinned, mut open) = existing_pages(&state, profile);
        let mut usable = Vec::new();
        let mut at = 0;
        while at < tabs.len() {
            let split = tabs[at].split_id.as_ref();
            let mut end = at + 1;
            while split.is_some() && end < tabs.len() && tabs[end].split_id.as_ref() == split {
                end += 1;
            }
            let unit: Vec<_> = (at..end)
                .map(|index| (index, &tabs[index]))
                .filter(|(_, t)| crate::import_readers::is_web_url(&t.url))
                .collect();
            at = end;
            if unit.len() < 2 {
                for (index, tab) in unit {
                    let seen = if tab.pin.is_some() || pinned_group {
                        &mut pinned
                    } else {
                        &mut open
                    };
                    if seen.insert(same_page_key(&tab.url)) {
                        usable.push((index, tab, false));
                    }
                }
                continue;
            }
            let seen = if unit[0].1.pin.is_some() || pinned_group {
                &mut pinned
            } else {
                &mut open
            };
            if unit
                .iter()
                .all(|(_, t)| seen.contains(&same_page_key(&t.url)))
            {
                continue;
            }
            for (_, tab) in &unit {
                seen.insert(same_page_key(&tab.url));
            }
            usable.extend(unit.into_iter().map(|(index, tab)| (index, tab, true)));
        }
        usable
    }

    pub(crate) fn insert_import_tabs(
        &self,
        profile: &ProfileId,
        window: arko_state::WindowId,
        usable: Vec<(usize, &IncomingTab, bool)>,
        group: Option<(&str, bool)>,
        after: Option<&arko_state::TabId>,
        finish: impl FnOnce(
            &mut arko_state::actions::Tx<'_>,
            &[(usize, arko_state::TabId)],
        ) -> Result<(), arko_state::ActionError>,
    ) -> Vec<(usize, arko_state::TabId)> {
        let row_index = (after.is_none()
            && usable
                .iter()
                .any(|(_, tab, _)| tab.pin == Some(arko_state::model::TabPin::Row)))
        .then(|| {
            let snap = self.store.snapshot();
            let pinned_members = arko_state::groups::pinned_group_members(&snap.groups);
            snap.windows.get(&window).map(|w| {
                w.tab_ids
                    .iter()
                    .rposition(|id| {
                        snap.tabs
                            .get(id)
                            .is_some_and(|t| t.is_pinned() || pinned_members.contains(id))
                    })
                    .map_or(0, |i| i + 1)
            })
        })
        .flatten();
        let mut made = Vec::with_capacity(usable.len());
        let result = self.store.dispatch_batch_with(|tx| {
            let mut loose = Vec::new();
            let mut panes: Vec<(String, Vec<arko_state::TabId>)> = Vec::new();
            let mut after_tab = after.cloned();
            for (index, tab, in_split) in usable {
                let Ok(snapshot) = serde_json::from_value::<arko_state::tabs::TabSnapshot>(json!({
                    "url": tab.url,
                    "title": tab.title,
                    "customTitle": tab.custom_title,
                    "pinnedUrl": tab.pin.is_some().then_some(&tab.url),
                    "profileId": profile.as_str(),
                })) else {
                    continue;
                };
                let mut new_tab = arko_state::actions::NewTab::restoring(snapshot);
                new_tab.background = true;
                new_tab.pin = tab.pin.clone();
                if tab.pin.is_none() {
                    new_tab.after = after_tab.clone();
                } else if tab.pin == Some(arko_state::model::TabPin::Row) {
                    if let Some(prev) = after_tab.as_ref() {
                        new_tab.after = Some(prev.clone());
                    } else {
                        new_tab.index = row_index;
                    }
                }
                let id = tx
                    .run_batch_action(arko_state::Action::NewTab {
                        window: window.clone(),
                        tab: new_tab,
                    })?
                    .tab
                    .clone()
                    .ok_or(arko_state::ActionError::Invalid("import created no tab"))?;
                if tab.pin.is_none() || tab.pin == Some(arko_state::model::TabPin::Row) {
                    after_tab = Some(id.clone());
                }
                if tab.pin.is_none() {
                    loose.push(id.clone());
                }
                if let Some(split) = tab.split_id.as_ref().filter(|_| in_split) {
                    match panes.iter_mut().find(|(key, _)| key == split) {
                        Some((_, ids)) => ids.push(id.clone()),
                        None => panes.push((split.clone(), vec![id.clone()])),
                    }
                }
                made.push((index, id));
            }
            if !made.is_empty() {
                tx.run_batch_action(arko_state::Action::SleepTabs {
                    tabs: made.iter().map(|(_, id)| id.clone()).collect(),
                })?;
            }
            if let Some((name, pinned_group)) = group
                && !loose.is_empty()
            {
                tx.run_batch_action(arko_state::Action::GroupTabs {
                    tabs: loose,
                    name: name.to_owned(),
                    pinned: pinned_group,
                })?;
            }
            for (_, ids) in panes {
                for chunk in ids.chunks(arko_state::splits::MAX_SPLIT_PANES) {
                    if chunk.len() >= 2 {
                        tx.run_batch_action(arko_state::Action::SplitTabs {
                            tabs: chunk.to_vec(),
                            orientation: arko_state::model::Orientation::Horizontal,
                        })?;
                    }
                }
            }
            finish(tx, &made)
        });
        if let Err(error) = result {
            log::debug!("import batch failed: {error}");
            return Vec::new();
        }
        made
    }
}
