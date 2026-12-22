use std::time::{Duration, Instant};

use arko_shell::{NativeWidget, WidgetContext};
use arko_theme::motion::ease;
use arko_theme::tokens::{capsule, opacity, space};
use gpui::{
    AnyElement, App, ElementId, FontWeight, Hsla, InteractiveElement, IntoElement, MouseButton,
    ParentElement, Rgba, SharedString, StatefulInteractiveElement, Styled, Window, degrees, div,
    prelude::*, px,
};
use serde_json::json;

use crate::content::load_color::legible_on;
use crate::content::toolbar::{current_toolbar_slot_context, dark_site_glass};
use crate::primitives::icons::{Icon, icon};
use crate::primitives::tokens::type_size;
use crate::sidebar::motion_clock;

pub fn shell_palette(p: &crate::look::Palette) -> arko_shell::ThemePalette {
    let mut palette = arko_shell::ThemePalette::empty();
    let surface_hover = p.panel.blend(if p.dark {
        p.control_hover
    } else {
        p.toolbar_hover
    });
    for (name, color) in [
        ("background", p.card),
        ("surface", p.panel),
        ("surface-hover", surface_hover),
        ("selected", p.row_selected),
        ("selection", p.selection),
        ("elevated", p.popover_fill),
        ("foreground", p.text),
        ("muted", p.text_secondary),
        ("accent", p.accent),
        ("accent-foreground", p.on_accent),
        ("border", p.divider),
        ("subtle", p.group_fill),
        ("danger", p.destructive),
        ("warning", p.warning),
        ("success", p.success),
    ] {
        palette.set(name, color);
    }
    palette
}

const HOVER_SPAN: Duration = Duration::from_millis(150);
const ACTIVE_SPAN: Duration = Duration::from_millis(170);
const PRESS_SPAN: Duration = Duration::from_millis(95);
const PRESS_SCALE: f32 = 0.965;

#[derive(Clone, Copy)]
struct Ramp {
    from: f32,
    to: f32,
    started: Option<Instant>,
}

impl Ramp {
    fn at(value: f32) -> Self {
        Self {
            from: value,
            to: value,
            started: None,
        }
    }

    fn sample(&self, now: Instant, span: Duration) -> (f32, bool) {
        let Some(started) = self.started else {
            return (self.to, false);
        };
        let elapsed = now.saturating_duration_since(started);
        if elapsed >= span {
            return (self.to, false);
        }
        let t = ease::out_cubic(elapsed.as_secs_f32() / span.as_secs_f32());
        (self.from + (self.to - self.from) * t, true)
    }

    fn set(&mut self, target: f32, now: Instant, span: Duration, instant: bool) {
        if (self.to - target).abs() <= f32::EPSILON {
            return;
        }
        if instant {
            self.from = target;
            self.to = target;
            self.started = None;
        } else {
            self.from = self.sample(now, span).0;
            self.to = target;
            self.started = Some(now);
        }
    }
}

struct PillState {
    hovered: bool,
    pressed: bool,
    hover: Ramp,
    press: Ramp,
    active: Ramp,
}

impl PillState {
    fn new(active: bool) -> Self {
        Self {
            hovered: false,
            pressed: false,
            hover: Ramp::at(0.0),
            press: Ramp::at(0.0),
            active: Ramp::at(if active { 1.0 } else { 0.0 }),
        }
    }
}

fn mix_color(from: Hsla, to: Hsla, t: f32) -> Hsla {
    let t = t.clamp(0.0, 1.0);
    if t <= 0.0 {
        return from;
    }
    if t >= 1.0 {
        return to;
    }
    let a = Rgba::from(from);
    let b = Rgba::from(to);
    if a.a <= 0.001 {
        return Rgba {
            r: b.r,
            g: b.g,
            b: b.b,
            a: b.a * t,
        }
        .into();
    }
    if b.a <= 0.001 {
        return Rgba {
            r: a.r,
            g: a.g,
            b: a.b,
            a: a.a * (1.0 - t),
        }
        .into();
    }
    let alpha = a.a * (1.0 - t) + b.a * t;
    if alpha <= 0.0001 {
        return gpui::transparent_black();
    }
    let inv = 1.0 / alpha;
    Rgba {
        r: (a.r * a.a * (1.0 - t) + b.r * b.a * t) * inv,
        g: (a.g * a.a * (1.0 - t) + b.g * b.a * t) * inv,
        b: (a.b * a.a * (1.0 - t) + b.b * b.a * t) * inv,
        a: alpha,
    }
    .into()
}

fn luminance(color: Hsla) -> f32 {
    let rgb = Rgba::from(color);
    0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
}

fn contrasting_ink(fill: Hsla) -> Hsla {
    if luminance(fill) > 0.52 {
        Rgba {
            r: 0.09,
            g: 0.09,
            b: 0.11,
            a: 0.96,
        }
        .into()
    } else {
        Rgba {
            r: 0.99,
            g: 0.99,
            b: 1.0,
            a: 0.98,
        }
        .into()
    }
}

pub struct ToolbarPillWidget;

impl NativeWidget for ToolbarPillWidget {
    fn props_type(&self) -> &str {
        "{ label?: string; icon?: string; active?: boolean }"
    }

    fn events(&self) -> &[(&'static str, &'static str)] {
        &[("click", "null")]
    }

    fn doc(&self) -> Option<&str> {
        Some(
            "A capsule action pill tailored for Arko's top toolbar, adapting automatically to live website toolbar tints, light/dark modes, and glass.",
        )
    }

    fn render(&self, cx: WidgetContext<'_>, window: &mut Window, app: &mut App) -> AnyElement {
        let label =
            SharedString::from(super::clip(cx.prop_str("label").unwrap_or("Chat"), 48).to_owned());
        let icon_name = cx.prop_str("icon").unwrap_or("Sparkles").trim();
        let glyph = super::named_icon(icon_name).unwrap_or(Icon::Sparkles);
        let active = cx.prop_bool("active").unwrap_or(false);

        let scope = current_toolbar_slot_context();
        let height = scope.map_or(28.0, |s| s.button_height);
        let compact = height <= 24.0;
        let width = if compact { 56.0 } else { 64.0 };
        let glyph_size = if compact { 11.0 } else { 12.5 };
        let font_size = if compact {
            type_size::caption()
        } else {
            type_size::small()
        };

        let (
            rest_bg,
            hover_bg,
            press_bg,
            rest_border,
            hover_border,
            rest_fg,
            rest_icon,
            active_bg,
            active_hover_bg,
            active_fg,
        ) = if let Some(scope) = scope {
            let ink = scope.ink;
            let dark_bar = dark_site_glass(&ink);
            let backdrop = ink.fill.unwrap_or_else(|| {
                if dark_bar {
                    Rgba {
                        r: 0.14,
                        g: 0.14,
                        b: 0.16,
                        a: 1.0,
                    }
                    .into()
                } else {
                    Rgba {
                        r: 0.96,
                        g: 0.96,
                        b: 0.97,
                        a: 1.0,
                    }
                    .into()
                }
            });
            let base_pill = if scope.glass && dark_bar {
                crate::content::toolbar::glass_rest(&ink)
            } else {
                ink.pill
            };
            let lifted_hover = if scope.glass && dark_bar {
                base_pill.blend(ink.hover)
            } else {
                ink.hover.blend(ink.pill.opacity(opacity::RING))
            };
            let pressed_fill = ink.pressed.blend(ink.hover.opacity(opacity::TINT_HOVER));
            let border_rest = ink.divider;
            let border_hover = mix_color(ink.divider, ink.text.opacity(opacity::TINT_BLEND), 0.55);
            let sparkle = legible_on(scope.accent, backdrop);
            let solid_active = ink.text.opacity(opacity::NEAR_OPAQUE);
            let solid_active_hover = ink.text.opacity(opacity::STRONG);
            let on_active = contrasting_ink(ink.text);
            (
                base_pill,
                lifted_hover,
                pressed_fill,
                border_rest,
                border_hover,
                ink.text,
                sparkle,
                solid_active,
                solid_active_hover,
                on_active,
            )
        } else {
            let surface = super::color(&cx, "surface");
            let hover = super::color(&cx, "surface-hover");
            let selected = cx.palette.get("selected").unwrap_or(hover);
            let border = super::color(&cx, "border");
            let fg = super::color(&cx, "foreground");
            let accent = super::color(&cx, "accent");
            let on_active = contrasting_ink(fg);
            (
                surface.opacity(opacity::NEAR_OPAQUE),
                hover,
                selected,
                border.opacity(opacity::CAPTION_GLYPH),
                mix_color(border, fg.opacity(opacity::TINT_BLEND), 0.5),
                fg,
                accent,
                fg.opacity(opacity::NEAR_OPAQUE),
                fg.opacity(opacity::STRONG),
                on_active,
            )
        };

        let instant = app.reduce_motion() || motion_clock::still();
        let now = motion_clock::now();
        let state = window.use_keyed_state(
            ElementId::Name(SharedString::from(format!("toolbar-pill:{}", cx.id))),
            app,
            |_, _| PillState::new(active),
        );
        let (hover_t, press_t, active_t, moving) = state.update(app, |pill, _| {
            pill.active
                .set(if active { 1.0 } else { 0.0 }, now, ACTIVE_SPAN, instant);
            if instant {
                let h = if pill.hovered { 1.0 } else { 0.0 };
                let p = if pill.pressed { 1.0 } else { 0.0 };
                let a = if active { 1.0 } else { 0.0 };
                pill.hover = Ramp::at(h);
                pill.press = Ramp::at(p);
                pill.active = Ramp::at(a);
                return (h, p, a, false);
            }
            let (h, hm) = pill.hover.sample(now, HOVER_SPAN);
            let (p, pm) = pill.press.sample(now, PRESS_SPAN);
            let (a, am) = pill.active.sample(now, ACTIVE_SPAN);
            if !hm {
                pill.hover.started = None;
            }
            if !pm {
                pill.press.started = None;
            }
            if !am {
                pill.active.started = None;
            }
            (h, p, a, hm || pm || am)
        });
        if moving {
            window.request_animation_frame();
        }

        let closed_bg = mix_color(mix_color(rest_bg, hover_bg, hover_t), press_bg, press_t);
        let open_bg = mix_color(active_bg, active_hover_bg, hover_t.max(press_t));
        let fill = mix_color(closed_bg, open_bg, active_t);

        let closed_border = mix_color(rest_border, hover_border, hover_t);
        let border = mix_color(closed_border, open_bg, active_t);

        let text_ink = mix_color(rest_fg, active_fg, active_t);
        let icon_ink = mix_color(rest_icon, active_fg, active_t);

        let pill_scale = if instant {
            1.0
        } else {
            1.0 + (PRESS_SCALE - 1.0) * press_t
        };
        let sparkle_scale = if instant {
            1.0
        } else {
            1.0 + 0.08 * hover_t - 0.04 * press_t
        };
        let sparkle_deg = if instant {
            0.0
        } else {
            -7.0 * hover_t + 12.0 * active_t
        };

        let emitter = cx.emitter.clone();
        let hover_state = state.clone();
        let down_state = state.clone();
        let up_state = state.clone();
        let out_state = state;
        let corner = capsule(height);

        super::styled(
            div()
                .id(cx.id)
                .debug_selector(|| "toolbar-pill".to_owned())
                .flex()
                .flex_none()
                .items_center()
                .justify_center()
                .gap(px(if compact { space::XXS } else { space::XS + 1.0 }))
                .w(px(width))
                .h(px(height))
                .rounded(px(corner))
                .bg(fill)
                .border_1()
                .border_color(border)
                .text_size(px(font_size))
                .font_weight(FontWeight::MEDIUM)
                .text_color(text_ink)
                .whitespace_nowrap()
                .cursor_pointer()
                .when(pill_scale != 1.0, |el| el.scale(pill_scale))
                .on_hover(move |hovered, win, cx_app| {
                    let now = motion_clock::now();
                    let instant = cx_app.reduce_motion() || motion_clock::still();
                    hover_state.update(cx_app, |pill, _| {
                        pill.hovered = *hovered;
                        pill.hover
                            .set(if *hovered { 1.0 } else { 0.0 }, now, HOVER_SPAN, instant);
                        if !*hovered && pill.pressed {
                            pill.pressed = false;
                            pill.press.set(0.0, now, PRESS_SPAN, instant);
                        }
                    });
                    win.refresh();
                })
                .on_mouse_down(MouseButton::Left, move |_, win, cx_app| {
                    cx_app.stop_propagation();
                    let now = motion_clock::now();
                    let instant = cx_app.reduce_motion() || motion_clock::still();
                    down_state.update(cx_app, |pill, _| {
                        pill.pressed = true;
                        pill.press.set(1.0, now, PRESS_SPAN, instant);
                    });
                    win.refresh();
                })
                .on_mouse_up(MouseButton::Left, move |_, win, cx_app| {
                    let now = motion_clock::now();
                    let instant = cx_app.reduce_motion() || motion_clock::still();
                    up_state.update(cx_app, |pill, _| {
                        pill.pressed = false;
                        pill.press.set(0.0, now, PRESS_SPAN, instant);
                    });
                    win.refresh();
                })
                .on_mouse_up_out(MouseButton::Left, move |_, win, cx_app| {
                    let now = motion_clock::now();
                    let instant = cx_app.reduce_motion() || motion_clock::still();
                    out_state.update(cx_app, |pill, _| {
                        pill.pressed = false;
                        pill.press.set(0.0, now, PRESS_SPAN, instant);
                    });
                    win.refresh();
                })
                .on_click(move |_, _, cx_app| {
                    cx_app.stop_propagation();
                    emitter.emit("click", &json!(null));
                })
                .child(
                    div()
                        .flex()
                        .flex_none()
                        .items_center()
                        .justify_center()
                        .size(px(glyph_size))
                        .when(sparkle_scale != 1.0, |el| el.scale(sparkle_scale))
                        .when(sparkle_deg.abs() > 0.01, |el| {
                            el.rotate(degrees(sparkle_deg))
                        })
                        .child(icon(glyph, glyph_size, icon_ink)),
                )
                .child(div().child(label)),
            cx.style,
        )
        .into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::content::toolbar::site_ink;

    #[test]
    fn shell_surface_hover_stays_opaque_and_distinct_from_surface() {
        let state = crate::mock::fresh_state();
        for appearance in [gpui::WindowAppearance::Dark, gpui::WindowAppearance::Light] {
            let p = crate::look::Look::new(&state, "missing", appearance).p;
            let palette = shell_palette(&p);
            let surface = Rgba::from(palette.get("surface").unwrap());
            let hover = Rgba::from(palette.get("surface-hover").unwrap());
            assert!(
                hover.a > 0.99,
                "surface-hover must be opaque so hovering bg-surface pills never washes out"
            );
            assert_ne!(surface, hover);
        }
    }

    #[test]
    fn toolbar_pill_contrasts_on_warm_cream_and_dark_site_toolbars() {
        let cream = site_ink(arko_theme::RgbaColor::hex(0xF6E7D7));
        assert!(!dark_site_glass(&cream));
        assert!(luminance(cream.text) < 0.25);
        assert!(luminance(contrasting_ink(cream.text)) > 0.9);

        let night = site_ink(arko_theme::RgbaColor::hex(0x0D1117));
        assert!(dark_site_glass(&night));
        assert!(luminance(night.text) > 0.8);
        assert!(luminance(contrasting_ink(night.text)) < 0.15);
    }
}
