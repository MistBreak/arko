use super::{COMMANDS, Command, CommandSpec, InLittleArko, Scope};

pub const DESKTOP_KEYS: &[(&str, &[&str])] = &[
    ("focusCommandBar", &["⌘L", "F6", "⌥D"]),
    ("reload", &["⌘R", "F5"]),
    ("forceReload", &["⇧⌘R", "⇧F5"]),
    ("devTools", &["⇧⌘I", "⌥⌘I"]),
    ("emailPageLocation", &[]),
    ("showHistory", &["⌘H"]),
    ("viewSource", &["⌘U"]),
    ("clearBrowsingData", &["⇧⌘⌦"]),
    ("manageBookmarks", &["⇧⌘O"]),
    ("findNext", &["⌘G", "F3"]),
    ("findPrevious", &["⇧⌘G", "⇧F3"]),
    ("jumpToSelection", &[]),
    ("downloads", &["⌘J", "⌥⌘L"]),
    ("javaScriptConsole", &["⇧⌘J", "⌥⌘J"]),
    ("zoomIn", &["⌘=", "⇧⌘=", "⌘+"]),
    ("openSplitPane", &["⌘\\"]),
    ("back", &["⌘[", "⌥←"]),
    ("forward", &["⌘]", "⌥→"]),
    ("nextTab", &["⇧⌘]", "⌘⇟", "⌥⌘↓"]),
    ("previousTab", &["⇧⌘[", "⌘⇞", "⌥⌘↑"]),
    ("openSplitPaneBelow", &["⇧⌘\\"]),
    ("moveSplitPaneLeft", &["⌥⇧←"]),
    ("moveSplitPaneRight", &["⌥⇧→"]),
    ("moveSplitPaneUp", &["⌥⇧↑"]),
    ("moveSplitPaneDown", &["⌥⇧↓"]),
    ("moveTabDown", &["⇧⌘⇟"]),
    ("moveTabUp", &["⇧⌘⇞"]),
    ("tabSwitcher:forward", &["⌘⇥"]),
    ("tabSwitcher:backward", &["⇧⌘⇥"]),
    ("std:quit:", &["⇧⌘Q"]),
    ("std:toggleFullScreen:", &["F11"]),
    ("std:hide:", &[]),
    ("std:hideOtherApplications:", &[]),
    ("std:unhideAllApplications:", &[]),
    ("std:performMiniaturize:", &[]),
    ("std:miniaturizeAll:", &[]),
];

impl Command {
    pub fn spec(self) -> &'static CommandSpec {
        &COMMANDS[self as usize]
    }

    pub fn acts_on_peek(self) -> bool {
        use Command::*;
        matches!(
            self,
            FocusCommandBar | Reload | ForceReload | Stop | Back | Forward
        ) || matches!(
            self,
            ZoomIn | ZoomOut | ZoomReset | DevTools | ToggleDevTools
        ) || matches!(
            self,
            JavaScriptConsole | InspectElements | ViewSource | HideElement
        ) || matches!(
            self,
            ToggleMute | CopyUrl | CopyUrlAsMarkdown | Cast | Share | Print
        ) || matches!(
            self,
            SavePage | InstallPageAsApp | OpenInApp | PrintWithSystemDialog
        ) || matches!(
            self,
            ToggleReader | ToggleAdaptiveDarkModeForSite | FindInPage
        ) || matches!(
            self,
            FindAndReplace | UseSelectionForFind | FindNext | FindPrevious
        )
    }

    pub fn id(self) -> &'static str {
        self.key()
    }

    pub fn title(self, arg: Option<&str>) -> &'static str {
        self.spec().shown_title(arg)
    }

    pub fn parse_id(id: &str) -> Option<(Command, Option<&str>)> {
        if let Some(command) = Command::from_key(id) {
            return Some((command, None));
        }
        let (name, arg) = id.split_once(':')?;
        Some((Command::from_key(name)?, Some(arg)))
    }

    pub fn is_app_wide(self) -> bool {
        self.spec().scope == Scope::App
    }

    pub fn allowed_in_little_arko(self) -> bool {
        self.spec().little_arko != InLittleArko::Off
    }
}
