use crate::coordinator::AppCoordinator;
use crate::global_hotkey::search::HotKeyRole;

impl AppCoordinator {
    pub(crate) fn open_little_arko_from_shortcut(&self, activation: Option<String>) {
        arko_telemetry::counts::count("little_arko_global_shortcut_opens");
        self.summon_little_arko(None, "little_arko_global_shortcut_behind", activation);
    }

    pub(crate) fn toggle_little_search_from_shortcut(&self, activation: Option<String>) {
        arko_telemetry::counts::count("little_arko_search_shortcut_presses");
        self.toggle_little_search(activation);
    }

    pub(crate) fn global_shortcut_pressed(&self, role: HotKeyRole, activation: Option<String>) {
        match role {
            HotKeyRole::Little => {
                log::info!("the Little Arko shortcut was pressed in another app");
                self.open_little_arko_from_shortcut(activation);
            }
            HotKeyRole::Search => {
                log::info!("the Search with Little Arko shortcut was pressed");
                self.toggle_little_search_from_shortcut(activation);
            }
        }
    }
}
