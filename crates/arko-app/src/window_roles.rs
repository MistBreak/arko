use std::cell::RefCell;

use arko_engine::NativeWindowHandle;
use arko_platform::HostWindowHandle;
pub use arko_platform::WindowRole;
use arko_state::WindowId;
use arko_state::windows::WindowKind;
use arko_ui::UiHost;
use arko_ui::host::UtilityWindowKind;

use crate::AppCoordinator;

pub const STANDARD_SUBROLE: &str = "AXStandardWindow";

pub fn utility_role(kind: UtilityWindowKind) -> WindowRole {
    match kind {
        UtilityWindowKind::Settings
        | UtilityWindowKind::Import
        | UtilityWindowKind::Onboarding
        | UtilityWindowKind::Intro => WindowRole::Dialog,
        UtilityWindowKind::PluginInspector => WindowRole::Floating,
    }
}

pub fn browser_role(kind: WindowKind) -> Option<WindowRole> {
    (kind == WindowKind::LittleArko).then_some(WindowRole::Floating)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WindowLayer {
    Normal,
    AboveOtherApps,
}

pub const NORMAL_LEVEL: isize = 0;
pub const FLOATING_LEVEL: isize = 3;

impl WindowLayer {
    pub const fn level(self) -> isize {
        match self {
            WindowLayer::Normal => NORMAL_LEVEL,
            WindowLayer::AboveOtherApps => FLOATING_LEVEL,
        }
    }
}

pub fn browser_layer(kind: WindowKind) -> WindowLayer {
    let _ = kind;
    WindowLayer::Normal
}

pub fn browser_window_layer(
    kind: WindowKind,
    child_popup: bool,
    floating_window_open: bool,
) -> WindowLayer {
    if kind == WindowKind::LittleArko && child_popup && floating_window_open {
        WindowLayer::AboveOtherApps
    } else {
        browser_layer(kind)
    }
}

pub fn utility_layer(floating_window_open: bool) -> WindowLayer {
    if floating_window_open {
        WindowLayer::AboveOtherApps
    } else {
        WindowLayer::Normal
    }
}

pub fn keep_above_other_apps(window: &mut gpui::Window) -> bool {
    crate::host_window::keep_above_other_apps(window)
}

pub fn toggle_keep_on_top(window: &mut gpui::Window) -> Option<bool> {
    crate::host_window::toggle_keep_on_top(window)
}

pub fn utility_keeps_on_top(
    kind: UtilityWindowKind,
    kept_on_top: bool,
    floating_browser_open: bool,
) -> Option<bool> {
    if kind == UtilityWindowKind::Intro {
        return None;
    }
    let wanted = utility_layer(floating_browser_open) == WindowLayer::AboveOtherApps;
    (kept_on_top != wanted).then_some(wanted)
}

pub fn utility_level(
    kind: UtilityWindowKind,
    current: isize,
    floating_browser_open: bool,
) -> Option<isize> {
    if kind == UtilityWindowKind::Intro || current > FLOATING_LEVEL {
        return None;
    }
    let wanted = utility_layer(floating_browser_open).level();
    (current != wanted).then_some(wanted)
}

fn floats_above_other_apps(window: &mut gpui::Window) -> bool {
    crate::host_window::floats_above_other_apps(window)
}

fn settle_utility_level(window: &mut gpui::Window, kind: UtilityWindowKind, floating: bool) {
    crate::popup_host::with_bridge(|host| host.settle_utility(window, kind, floating));
}

thread_local! {
    static UTILITIES: RefCell<Vec<(gpui::AnyWindowHandle, UtilityWindowKind)>> =
        const { RefCell::new(Vec::new()) };
}

pub fn mark_browser_window(
    coordinator: &AppCoordinator,
    handle: gpui::AnyWindowHandle,
    window: &WindowId,
    kind: WindowKind,
    cx: &mut gpui::App,
) {
    let child_popup = coordinator.opens_as_child_popup(window);
    let floating_open = child_popup && floating_browser_open(coordinator, cx);
    let layer = browser_window_layer(kind, child_popup, floating_open);
    let kept = handle
        .update(cx, |_, native_window, _| {
            if let Some(native) = crate::window_frames::utility_native(native_window) {
                describe_browser_window(native, kind);
            }
            layer == WindowLayer::AboveOtherApps && keep_above_other_apps(native_window)
        })
        .unwrap_or(false);
    if kept {
        arko_ui::sidebar::strip_drag::note_window_floating(window, true);
        settle_utilities(true, cx);
    }
}

pub fn forget_floating(window: Option<&WindowId>) {
    if let Some(window) = window {
        arko_ui::sidebar::strip_drag::note_window_floating(window, false);
    }
}

pub fn float_utility(window: &mut gpui::Window, kind: UtilityWindowKind) {
    if let Some(native) = crate::window_frames::utility_native(window) {
        float_for_window_managers(native, utility_role(kind));
    }
    let handle = window.window_handle();
    UTILITIES.with_borrow_mut(|utilities| {
        utilities.retain(|(known, _)| *known != handle);
        utilities.push((handle, kind));
    });
}

fn browser_windows(coordinator: &AppCoordinator) -> Vec<gpui::AnyWindowHandle> {
    coordinator.bridge.lock().gpui.values().copied().collect()
}

pub fn floating_browser_open(coordinator: &AppCoordinator, cx: &mut gpui::App) -> bool {
    browser_windows(coordinator).into_iter().any(|handle| {
        handle
            .update(cx, |_, window, _| floats_above_other_apps(window))
            .unwrap_or(false)
    })
}

pub fn restack_utilities(coordinator: &AppCoordinator, cx: &mut gpui::App) {
    let floating = floating_browser_open(coordinator, cx);
    settle_utilities(floating, cx);
}

fn settle_utilities(floating: bool, cx: &mut gpui::App) {
    let utilities = UTILITIES.with_borrow(Clone::clone);
    let closed: Vec<gpui::AnyWindowHandle> = utilities
        .into_iter()
        .filter(|(handle, kind)| {
            handle
                .update(cx, |_, window, _| {
                    settle_utility_level(window, *kind, floating)
                })
                .is_err()
        })
        .map(|(handle, _)| handle)
        .collect();
    if !closed.is_empty() {
        UTILITIES.with_borrow_mut(|utilities| {
            utilities.retain(|(handle, _)| !closed.contains(handle));
        });
    }
}

pub fn bring_app_forward(activate: bool, cx: &mut gpui::App) {
    if activate {
        cx.activate(true);
    }
}

pub fn float_for_window_managers(window: NativeWindowHandle, role: WindowRole) {
    if let Some(handle) = HostWindowHandle::from_ptr(window.0) {
        crate::host_window::set_window_role(handle, role);
    }
}

pub fn describe_browser_window(window: NativeWindowHandle, kind: WindowKind) {
    if let Some(handle) = HostWindowHandle::from_ptr(window.0) {
        crate::host_window::set_window_accessibility_title(handle);
        if let Some(role) = browser_role(kind) {
            crate::host_window::set_window_role(handle, role);
        }
    }
}

pub fn accessibility_title_of(window: NativeWindowHandle) -> Option<String> {
    HostWindowHandle::from_ptr(window.0).and_then(crate::host_window::accessibility_title)
}

pub fn subrole_of(window: NativeWindowHandle) -> Option<String> {
    HostWindowHandle::from_ptr(window.0).and_then(crate::host_window::accessibility_subrole)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settings_import_onboarding_and_intro_float_as_dialogs() {
        for kind in [
            UtilityWindowKind::Settings,
            UtilityWindowKind::Import,
            UtilityWindowKind::Onboarding,
            UtilityWindowKind::Intro,
        ] {
            assert_eq!(utility_role(kind).subrole(), "AXDialog", "{kind:?}");
        }
    }

    #[test]
    fn little_arko_floats_and_main_windows_keep_tiling() {
        assert_eq!(
            browser_role(WindowKind::LittleArko).map(WindowRole::subrole),
            Some("AXFloatingWindow")
        );
        assert_eq!(browser_role(WindowKind::Main), None);
        assert_eq!(browser_role(WindowKind::Incognito), None);
    }

    #[test]
    fn floating_windows_answer_a_subrole_aerospace_tracks() {
        assert_eq!(
            utility_role(UtilityWindowKind::PluginInspector).subrole(),
            "AXFloatingWindow"
        );
        assert_ne!(WindowRole::Floating.subrole(), "AXSystemFloatingWindow");
    }

    #[test]
    fn browser_windows_open_at_normal_level_while_child_popups_join_pinned_little_arko() {
        for kind in [
            WindowKind::LittleArko,
            WindowKind::Main,
            WindowKind::Incognito,
        ] {
            assert_eq!(browser_layer(kind), WindowLayer::Normal);
            assert_eq!(
                browser_window_layer(kind, false, false),
                WindowLayer::Normal
            );
            assert_eq!(browser_window_layer(kind, false, true), WindowLayer::Normal);
            assert_eq!(browser_window_layer(kind, true, false), WindowLayer::Normal);
        }
        assert_eq!(
            browser_window_layer(WindowKind::LittleArko, true, true),
            WindowLayer::AboveOtherApps
        );
        assert_eq!(WindowLayer::AboveOtherApps.level(), 3);
        assert_eq!(WindowLayer::Normal.level(), 0);
    }

    #[test]
    fn utilities_keep_on_top_only_while_a_kept_on_top_browser_window_is_open() {
        for kind in [
            UtilityWindowKind::Settings,
            UtilityWindowKind::Import,
            UtilityWindowKind::Onboarding,
            UtilityWindowKind::PluginInspector,
        ] {
            assert_eq!(
                utility_keeps_on_top(kind, false, true),
                Some(true),
                "{kind:?}"
            );
            assert_eq!(utility_keeps_on_top(kind, true, true), None, "{kind:?}");
            assert_eq!(
                utility_keeps_on_top(kind, true, false),
                Some(false),
                "{kind:?}"
            );
            assert_eq!(utility_keeps_on_top(kind, false, false), None, "{kind:?}");
        }
        for kept in [true, false] {
            for floating in [true, false] {
                assert_eq!(
                    utility_keeps_on_top(UtilityWindowKind::Intro, kept, floating),
                    None
                );
            }
        }
    }

    #[test]
    fn utility_windows_open_above_a_floating_window_and_normal_otherwise() {
        assert_eq!(utility_layer(true), WindowLayer::AboveOtherApps);
        assert_eq!(utility_layer(false), WindowLayer::Normal);
    }

    #[test]
    fn utilities_rise_with_a_floating_browser_window_and_settle_back_once_it_goes() {
        for kind in [
            UtilityWindowKind::Settings,
            UtilityWindowKind::Import,
            UtilityWindowKind::Onboarding,
            UtilityWindowKind::PluginInspector,
        ] {
            assert_eq!(
                utility_level(kind, NORMAL_LEVEL, true),
                Some(FLOATING_LEVEL)
            );
            assert_eq!(utility_level(kind, FLOATING_LEVEL, true), None);
            assert_eq!(
                utility_level(kind, FLOATING_LEVEL, false),
                Some(NORMAL_LEVEL)
            );
            assert_eq!(utility_level(kind, NORMAL_LEVEL, false), None);
        }
    }

    #[test]
    fn intro_and_any_utility_above_floating_keep_their_own_level() {
        for floating in [true, false] {
            assert_eq!(utility_level(UtilityWindowKind::Intro, 25, floating), None);
            assert_eq!(
                utility_level(UtilityWindowKind::Intro, NORMAL_LEVEL, floating),
                None
            );
            assert_eq!(
                utility_level(UtilityWindowKind::Settings, 25, floating),
                None
            );
        }
    }
}
