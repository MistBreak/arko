use super::{Control, Custom, Pane, Row, When, row};

pub(super) const OPEN_LINKS: Row = row("tabs.openLinksInLittleArko", Pane::Tabs, "Links", "Open links from other apps in Little Arko", Control::Custom(Custom::LinksInLittleArko))
.says("⌘O moves the page to Arko. Closing the window discards it.")
.keys("little arko little arc arc little window small window mini window external links links from other apps open links discord slack mail messages");

pub(super) const OPENS_NEW_TAB_LINKS: Row = row(
    "tabs.littleArkoOpensNewTabLinks",
    Pane::Tabs,
    "Links",
    "Keep new-tab links inside a Little Arko window",
    Control::Toggle("littleArkoOpensNewTabLinks"),
)
.says("New-tab links load in place. ⌘-click still opens behind.")
.keys("target blank new tab links inside little arko load right there behind command click");

pub(super) const SHORTCUT_FROM_ANY_APP: Row = row("tabs.littleArkoShortcutFromAnyApp", Pane::Tabs, "Links", "Shortcut opens Little Arko from other apps", Control::Toggle("littleArkoShortcutFromAnyApp"))
.says("Its shortcut works while another app is in front.")
.keys("global shortcut global hotkey hotkey shortcut any app other apps system wide option command n new little arko window in front")
.when(When::GlobalShortcut, "");

pub(super) const STAYS_ON_TOP: Row = row("tabs.littleArkoStaysOnTop", Pane::Tabs, "Links", "Keep Little Arko on top of other windows", Control::Toggle("littleArkoStaysOnTop"))
.says("Off, new Little Arko windows go behind the app you click.")
.keys("always on top float floating in front stays on top keep window on top behind little arc little arko normal window focus")
.when(When::KeepOnTop, "");
