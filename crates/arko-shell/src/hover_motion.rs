use std::time::{Duration, Instant};

use arko_theme::motion::ease;
use gpui::{
    App, ElementId, Entity, Fill, Hsla, InteractiveElement, MouseButton, Rgba, SharedString,
    StyleRefinement, Styled, Window,
};

use crate::style::CompiledStyle;

const HOVER_DURATION: Duration = Duration::from_millis(145);
const PRESS_DURATION: Duration = Duration::from_millis(95);
const SHELL_PRESS_SCALE: f32 = 0.982;

#[derive(Clone, Copy, Default)]
struct ScalarRamp {
    from: f32,
    to: f32,
    started: Option<Instant>,
}

impl ScalarRamp {
    fn value_at(&self, now: Instant, span: Duration) -> (f32, bool) {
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

    fn retarget(&mut self, target: f32, now: Instant, span: Duration, instant: bool) {
        if (self.to - target).abs() <= f32::EPSILON {
            return;
        }
        if instant {
            self.from = target;
            self.to = target;
            self.started = None;
        } else {
            self.from = self.value_at(now, span).0;
            self.to = target;
            self.started = Some(now);
        }
    }
}

#[derive(Default)]
pub(crate) struct HoverMotion {
    hovered: bool,
    pressed: bool,
    hover: ScalarRamp,
    press: ScalarRamp,
}

impl HoverMotion {
    pub(crate) fn state_for(
        id: &ElementId,
        style: Option<&CompiledStyle>,
        window: &mut Window,
        cx: &mut App,
    ) -> Option<Entity<Self>> {
        let animated = style.is_some_and(|s| s.hover.is_some() || s.active.is_some());
        animated.then(|| {
            window.use_keyed_state(
                ElementId::Name(SharedString::from(format!("shell-hover:{id}"))),
                cx,
                |_, _| Self::default(),
            )
        })
    }

    pub(crate) fn set_hovered(&mut self, hovered: bool, now: Instant, reduce: bool) {
        self.hovered = hovered;
        if !hovered && self.pressed {
            self.pressed = false;
            self.press.retarget(0.0, now, PRESS_DURATION, reduce);
        }
        self.hover
            .retarget(if hovered { 1.0 } else { 0.0 }, now, HOVER_DURATION, reduce);
    }

    pub(crate) fn set_pressed(&mut self, pressed: bool, now: Instant, reduce: bool) {
        self.pressed = pressed;
        self.press
            .retarget(if pressed { 1.0 } else { 0.0 }, now, PRESS_DURATION, reduce);
    }

    pub(crate) fn sample(&mut self, now: Instant, reduce: bool) -> (f32, f32, bool) {
        if reduce {
            let h = if self.hovered { 1.0 } else { 0.0 };
            let p = if self.pressed { 1.0 } else { 0.0 };
            self.hover = ScalarRamp {
                from: h,
                to: h,
                started: None,
            };
            self.press = ScalarRamp {
                from: p,
                to: p,
                started: None,
            };
            return (h, p, false);
        }
        let (h, hm) = self.hover.value_at(now, HOVER_DURATION);
        let (p, pm) = self.press.value_at(now, PRESS_DURATION);
        if !hm {
            self.hover.started = None;
        }
        if !pm {
            self.press.started = None;
        }
        (h, p, hm || pm)
    }
}

pub(crate) fn attach_press_release<E: InteractiveElement>(
    mut element: E,
    motion: Option<Entity<HoverMotion>>,
    has_down: bool,
    has_up: bool,
) -> E {
    let Some(state) = motion else {
        return element;
    };
    if !has_down {
        let down = state.clone();
        element = element.on_mouse_down(MouseButton::Left, move |_, win, app| {
            let reduce = app.reduce_motion();
            down.update(app, |m, _| m.set_pressed(true, Instant::now(), reduce));
            win.refresh();
        });
    }
    if !has_up {
        let up = state.clone();
        element = element.on_mouse_up(MouseButton::Left, move |_, win, app| {
            let reduce = app.reduce_motion();
            up.update(app, |m, _| m.set_pressed(false, Instant::now(), reduce));
            win.refresh();
        });
    }
    element.on_mouse_up_out(MouseButton::Left, move |_, win, app| {
        let reduce = app.reduce_motion();
        state.update(app, |m, _| m.set_pressed(false, Instant::now(), reduce));
        win.refresh();
    })
}

fn mix_premultiplied(from: Hsla, to: Hsla, t: f32) -> Hsla {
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

fn solid_fill(style: &StyleRefinement) -> Option<Hsla> {
    style
        .background
        .as_ref()
        .and_then(Fill::color)
        .and_then(|bg| bg.as_solid())
}

pub(crate) fn apply_animated_style<E: Styled>(
    element: &mut E,
    style: &CompiledStyle,
    state: &Entity<HoverMotion>,
    clickable: bool,
    window: &mut Window,
    cx: &mut App,
) {
    let reduce = cx.reduce_motion();
    let (hover_t, press_t, moving) = state.update(cx, |m, _| m.sample(Instant::now(), reduce));
    if moving {
        window.request_animation_frame();
    }
    let out = element.style();
    if hover_t > 0.0
        && let Some(hover) = &style.hover
    {
        if hover_t >= 0.999 {
            gpui::Refineable::refine(out, hover);
        } else {
            let base_bg = solid_fill(&style.base).unwrap_or_else(gpui::transparent_black);
            if let Some(hover_bg) = solid_fill(hover) {
                out.background = Some(Fill::from(mix_premultiplied(base_bg, hover_bg, hover_t)));
            }
            if let Some(hover_border) = hover.border_color {
                let base_border = style
                    .base
                    .border_color
                    .unwrap_or_else(|| hover_border.opacity(0.0));
                out.border_color = Some(mix_premultiplied(base_border, hover_border, hover_t));
            }
            if let Some(hover_text) = hover.text.color {
                if let Some(base_text) = style.base.text.color {
                    out.text.color = Some(mix_premultiplied(base_text, hover_text, hover_t));
                } else if hover_t >= 0.5 {
                    out.text.color = Some(hover_text);
                }
            }
            if let Some(hover_opacity) = hover.opacity {
                let base_opacity = style.base.opacity.unwrap_or(1.0);
                out.opacity = Some(base_opacity + (hover_opacity - base_opacity) * hover_t);
            }
            if hover_t >= 0.5 && hover.box_shadow.is_some() {
                out.box_shadow.clone_from(&hover.box_shadow);
            }
        }
    }
    if press_t > 0.0
        && let Some(active) = &style.active
    {
        if press_t >= 0.999 {
            gpui::Refineable::refine(out, active);
        } else {
            let cur_bg = solid_fill(out).unwrap_or_else(gpui::transparent_black);
            if let Some(active_bg) = solid_fill(active) {
                out.background = Some(Fill::from(mix_premultiplied(cur_bg, active_bg, press_t)));
            }
            if let Some(active_border) = active.border_color {
                let cur_border = out
                    .border_color
                    .unwrap_or_else(|| active_border.opacity(0.0));
                out.border_color = Some(mix_premultiplied(cur_border, active_border, press_t));
            }
            if let Some(active_opacity) = active.opacity {
                let cur_opacity = out.opacity.unwrap_or(1.0);
                out.opacity = Some(cur_opacity + (active_opacity - cur_opacity) * press_t);
            }
        }
    }
    if clickable && !reduce && press_t > 0.001 {
        let s = 1.0 + (SHELL_PRESS_SCALE - 1.0) * press_t;
        *out = std::mem::take(out).scale(s);
    }
}
