use arko_engine::NativeWindowHandle;
use arko_state::WindowId;
use arko_state::windows::WindowKind;
use arko_ui::UtilityWindowKind;

use crate::window_frames::{FrameSink, Placement};
pub use arko_ui::window::saved_frame::{flush, flush_all};

pub fn place_utility(_handle: NativeWindowHandle, _kind: UtilityWindowKind, _focus: bool) -> bool {
    false
}

pub fn rescale_utility(
    _handle: NativeWindowHandle,
    _kind: UtilityWindowKind,
    _was: f32,
    _now: f32,
) {
}

pub fn utility_native(_window: &mut gpui::Window) -> Option<NativeWindowHandle> {
    None
}

pub fn remember_utility_frame(_window: &mut gpui::Window, _kind: UtilityWindowKind) {}

pub fn place(_handle: NativeWindowHandle, _placement: &Placement<'_>) -> Option<[f64; 2]> {
    None
}

pub fn watch(
    _handle: NativeWindowHandle,
    _window: WindowId,
    _kind: WindowKind,
    _fit: Option<[f64; 2]>,
    _sink: FrameSink,
) {
}
