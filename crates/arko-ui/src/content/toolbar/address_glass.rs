use std::cell::Cell;
use std::time::{Duration, Instant};

use super::{ToolbarInk, dark_site_glass, glass_lit, glass_rest};
use crate::primitives::tokens::ease;
use crate::scale::px;
use crate::sidebar::motion_clock;
use gpui::{
    AnyElement, ElementId, Hsla, IntoElement, ParentElement, Rgba, SharedString, Styled, div,
    prelude::*,
};

const ADDRESS_HOVER_SPAN: Duration = Duration::from_millis(140);

#[derive(Clone, Copy, Debug)]
pub struct ToolbarSlotContext {
    pub ink: ToolbarInk,
    pub accent: Hsla,
    pub button_height: f32,
    pub glass: bool,
}

thread_local! {
    static SLOT_CONTEXT: Cell<Option<ToolbarSlotContext>> = const { Cell::new(None) };
}

struct SlotContextGuard(Option<ToolbarSlotContext>);

impl Drop for SlotContextGuard {
    fn drop(&mut self) {
        SLOT_CONTEXT.with(|slot| slot.set(self.0));
    }
}

pub fn with_toolbar_slot_context<R>(context: ToolbarSlotContext, run: impl FnOnce() -> R) -> R {
    let previous = SLOT_CONTEXT.with(|slot| slot.replace(Some(context)));
    let _guard = SlotContextGuard(previous);
    run()
}

pub fn current_toolbar_slot_context() -> Option<ToolbarSlotContext> {
    SLOT_CONTEXT.with(Cell::get)
}

pub(crate) fn site_aware_glass_lit(ink: &ToolbarInk, look: &crate::look::Look) -> Hsla {
    if !dark_site_glass(ink) {
        return ink.pill;
    }
    if !look.dark {
        return glass_rest(ink).blend(
            Rgba {
                r: 1.0,
                g: 1.0,
                b: 1.0,
                a: 0.08,
            }
            .into(),
        );
    }
    let lift = crate::primitives::theme_bridge::hsla(crate::primitives::glass::painted_glass_lift(
        &look.theme,
        crate::primitives::glass::GlassState::Rest,
        crate::primitives::glass::GlassState::Lit,
        look.glass_tint,
    ));
    glass_rest(ink).blend(lift)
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

#[derive(Clone, Copy)]
struct FaceFade {
    from: f32,
    to: f32,
    started: Option<Instant>,
}

#[derive(IntoElement)]
struct AddressFace {
    key: ElementId,
    radius: f32,
    rest: Hsla,
    lit: Hsla,
    hovered: bool,
    glass_rim: bool,
}

impl gpui::RenderOnce for AddressFace {
    fn render(self, window: &mut gpui::Window, cx: &mut gpui::App) -> impl IntoElement {
        let target = if self.hovered { 1.0 } else { 0.0 };
        let instant = cx.reduce_motion() || motion_clock::still();
        let now = motion_clock::now();
        let state = window.use_keyed_state(self.key, cx, |_, _| FaceFade {
            from: target,
            to: target,
            started: None,
        });
        let (t, moving) = state.update(cx, |fade, _| {
            let sample = |f: &FaceFade| match f.started {
                Some(at) => {
                    let elapsed = now.saturating_duration_since(at);
                    if elapsed >= ADDRESS_HOVER_SPAN {
                        (f.to, false)
                    } else {
                        let k = ease::out_cubic(
                            elapsed.as_secs_f32() / ADDRESS_HOVER_SPAN.as_secs_f32(),
                        );
                        (f.from + (f.to - f.from) * k, true)
                    }
                }
                None => (f.to, false),
            };
            if (fade.to - target).abs() > f32::EPSILON {
                if instant {
                    fade.from = target;
                    fade.to = target;
                    fade.started = None;
                } else {
                    fade.from = sample(fade).0;
                    fade.to = target;
                    fade.started = Some(now);
                }
            }
            if instant {
                fade.from = target;
                fade.to = target;
                fade.started = None;
                return (target, false);
            }
            let (val, running) = sample(fade);
            if !running {
                fade.started = None;
            }
            (val, running)
        });
        if moving {
            window.request_animation_frame();
        }
        let fill = mix_premultiplied(self.rest, self.lit, t);
        div()
            .absolute()
            .inset_0()
            .rounded(px(self.radius))
            .when(Rgba::from(fill).a > 0.0005, |this| this.bg(fill))
            .when(self.glass_rim, |this| {
                this.shadow(crate::primitives::glass::surface_edge_glow())
                    .children(crate::primitives::glass::surface_rim(
                        true,
                        self.radius,
                        crate::primitives::glass::SURFACE_GLASS_RIM_DARK,
                    ))
            })
    }
}

pub(super) fn address_face(
    tab_id: &str,
    ink: &ToolbarInk,
    look: &crate::look::Look,
    radius: f32,
    hovered: bool,
) -> AnyElement {
    let (rest, lit, glass_rim) = if look.glass {
        (glass_rest(ink), glass_lit(ink, look), dark_site_glass(ink))
    } else {
        (gpui::transparent_black(), ink.pill, false)
    };
    AddressFace {
        key: ElementId::Name(SharedString::from(format!("address-face:{tab_id}"))),
        radius,
        rest,
        lit,
        hovered,
        glass_rim,
    }
    .into_any_element()
}
