use arko_state::windows::Popover;
use arko_theme::tokens::opacity::TINT_BLEND;
use gpui::{AnyElement, Hsla, MouseButton, ParentElement, div, prelude::*};

use super::{DOWNLOADS_GLYPH, DOWNLOADS_SIZE, toggle_downloads_panel};
use crate::content::find_bar::with_shortcut;
use crate::content::toolbar::ToolbarInk;
use crate::keybindings::hint;
use crate::msg::{MenuTarget, Msg};
use crate::popovers::{downloads::ButtonSpot, drawn_anchor};
use crate::primitives::controls::{IconButton, progress_ring, tooltip};
use crate::primitives::icons::{Icon, icon};
use crate::window::chrome::Chrome;
use crate::window::place_at::PlaceAt;

pub fn downloads_button(c: &Chrome, spot: ButtonSpot) -> AnyElement {
    let p = *c.p;
    downloads_button_styled(
        c,
        spot,
        DOWNLOADS_SIZE,
        arko_theme::tokens::radius::toolbar(),
        (p.toolbar_hover, p.toolbar_pressed),
    )
}

pub fn downloads_button_in_toolbar(
    c: &Chrome,
    size: f32,
    radius: f32,
    ink: ToolbarInk,
) -> AnyElement {
    downloads_button_styled(
        c,
        ButtonSpot::Toolbar,
        size,
        radius,
        (ink.hover, ink.pressed),
    )
}

fn downloads_button_styled(
    c: &Chrome,
    spot: ButtonSpot,
    size: f32,
    radius: f32,
    fills: (Hsla, Hsla),
) -> AnyElement {
    let p = *c.p;
    let progress = c.state.downloads.active_progress();
    let open = c.window.chrome.downloads_open
        || matches!(c.window.chrome.popover, Some(Popover::Downloads));
    let tip = with_shortcut("Downloads", hint(c.state, "downloads"));
    let glyph = DOWNLOADS_GLYPH.min(size - 6.0);
    let ring_size = 19.0_f32.min(size - 3.0);
    let mut corner = radius;
    if spot == ButtonSpot::Footer {
        let themed = corner != arko_theme::tokens::radius::TOOLBAR;
        corner = crate::sidebar::footer_corner::footer_corner_radius(c, corner, themed);
    }
    IconButton::toolbar_surface_on(
        div(),
        "downloads-button",
        "Downloads",
        size,
        corner,
        open,
        fills,
    )
    .debug_selector(|| "downloads-button".into())
    .when(
        spot == ButtonSpot::Footer && crate::sidebar::footer_corner::in_window_corner(c),
        |this| this.continuous_corners(),
    )
    .observe_control_click(crate::press_telemetry::dead_click::DOWNLOADS)
    .on_mouse_down(MouseButton::Left, {
        let window_id = c.window.id.clone();
        move |event, _, cx| {
            crate::popovers::downloads::note_button_press(&window_id, event);
            cx.stop_propagation();
        }
    })
    .on_click({
        let emit = c.emit.clone();
        let window_id = c.window.id.clone();
        move |event, window, cx| {
            let pressed = matches!(event, gpui::ClickEvent::Mouse(_));
            toggle_downloads_panel(&emit, &window_id, open, pressed, window, cx);
        }
    })
    .on_mouse_down(MouseButton::Right, {
        let emit = c.emit.clone();
        move |event, window, cx| {
            cx.stop_propagation();
            emit.send(
                Msg::Menu(Some((MenuTarget::DownloadsButton, event.position))),
                window,
                cx,
            );
        }
    })
    .when(
        !open && !matches!(c.ui.menu, Some((MenuTarget::DownloadsButton, _))),
        |this| this.tooltip(tooltip(tip, c.p)),
    )
    .when_some(
        crate::pages::downloads::newest_draggable_download(c.state, &c.window.id),
        |this, newest| {
            crate::primitives::file_drag::drags_file_privately(
                this,
                &newest.path,
                newest.file,
                c.host
                    .file_icon(&newest.path, crate::primitives::file_drag::FILE_DRAG_ICON),
            )
        },
    )
    .on_drop({
        let emit = c.emit.clone();
        let window_id = c.window.id.clone();
        move |_: &crate::primitives::file_drag::PrivateFileDrag, window, cx| {
            toggle_downloads_panel(&emit, &window_id, open, true, window, cx);
        }
    })
    .child(drawn_anchor::probe(&c.window.id, spot.anchor(), open))
    .child(icon(Icon::ArrowDownCircle, glyph, p.downloads_tint))
    .when_some(progress, |this, fraction| {
        let track = p.downloads_tint.opacity(TINT_BLEND);
        let ring = progress_ring(ring_size, fraction as f32, track, p.form_accent);
        this.child(div().centred_overlay().child(ring))
    })
    .into_any_element()
}
