use std::collections::HashMap;
use std::sync::Arc;
use std::time::Instant;

use arko_state::docks::{DockEdge, DockOp, Docks};
use arko_state::{Action, WindowId};
use gpui::{
    AnyElement, App, Context, DragMoveEvent, IntoElement, ParentElement, Render, SharedString,
    Styled, Window, div, prelude::*,
};

use crate::UiHost;
use crate::chrome_slots::{self, DockPanel, SlotId};
use crate::look::Palette;
use crate::primitives::controls::CloseButton;
use crate::primitives::plugin_surface;
use crate::primitives::tokens::space;
use crate::scale::px;
use crate::window::layout::{ChromeLayout, Rect};
use crate::window::place_at::PlaceAt;

pub const HEADER: f32 = 28.0;
pub const SPLITTER: f32 = 6.0;
pub const APPEAR_MS: f32 = 210.0;

#[derive(Clone)]
pub struct RailPlan {
    pub edge: DockEdge,
    pub rect: Option<Rect>,
    pub panels: Vec<DockPanel>,
    pub handles: Vec<u64>,
    pub active: usize,
    pub slide: Option<(f32, f32)>,
}

#[derive(Clone)]
struct RightSlide {
    shown: bool,
    from: f32,
    to: f32,
    started: Instant,
    span_ms: f32,
    width: f32,
    cached: Option<RailPlan>,
}

impl RightSlide {
    fn at(&self, now: Instant) -> (f32, bool) {
        if self.span_ms <= 0.0 {
            return (self.to, false);
        }
        let t = now.saturating_duration_since(self.started).as_secs_f32() * 1000.0 / self.span_ms;
        if t >= 1.0 {
            return (self.to, false);
        }
        let eased = 1.0 - (1.0 - t).powi(4);
        (self.from + (self.to - self.from) * eased, true)
    }
}

crate::window::forget::window_state! {
    static RIGHT_SLIDES: HashMap<String, RightSlide>;
}

impl RailPlan {
    pub fn lit(&self, highlighted: Option<u64>) -> Option<u64> {
        highlighted.filter(|handle| self.handles.contains(handle))
    }
}

pub fn available_edges(docks: &Docks, private: bool) -> Vec<DockEdge> {
    let any_entries = DockEdge::ALL
        .into_iter()
        .any(|edge| chrome_slots::contributed_in(SlotId::dock(edge), private));
    if !chrome_slots::has_dock_panels() && !any_entries {
        return Vec::new();
    }
    let shown = chrome_slots::shown_dock_handles_in(docks, private);
    DockEdge::ALL
        .into_iter()
        .filter(|&edge| {
            let slot = SlotId::dock(edge);
            !chrome_slots::muted(slot)
                && (shown.iter().any(|(at, _, _)| *at == edge)
                    || chrome_slots::contributed_in(slot, private))
        })
        .collect()
}

pub fn toggle_ops(docks: &Docks, private: bool) -> Vec<DockOp> {
    let edges = available_edges(docks, private);
    if edges.is_empty() {
        return Vec::new();
    }
    let open: Vec<DockEdge> = edges
        .iter()
        .copied()
        .filter(|&edge| !docks.rail(edge).collapsed)
        .collect();
    if open.is_empty() {
        edges
            .into_iter()
            .map(|edge| DockOp::Open { edge })
            .collect()
    } else {
        open.into_iter()
            .map(|edge| DockOp::Collapse { edge })
            .collect()
    }
}

pub fn primary_panel_title(docks: &Docks, edge: DockEdge, private: bool) -> Option<SharedString> {
    let shown = chrome_slots::shown_dock_handles_in(docks, private);
    let here: Vec<&DockPanel> = shown
        .iter()
        .filter(|(at, _, _)| *at == edge)
        .map(|(_, _, panel)| panel)
        .collect();
    if here.is_empty() {
        return None;
    }
    let ids: Vec<&str> = here.iter().map(|panel| panel.id.as_ref()).collect();
    let active = docks.rail(edge).active_of(&ids);
    here.iter()
        .find(|panel| Some(panel.id.as_ref()) == active)
        .or_else(|| here.first())
        .map(|panel| panel.title.clone())
}

pub fn plan(docks: &Docks, private: bool) -> Vec<RailPlan> {
    let any_entries = DockEdge::ALL
        .into_iter()
        .any(|edge| chrome_slots::contributed_in(SlotId::dock(edge), private));
    if !chrome_slots::has_dock_panels() && !any_entries {
        return Vec::new();
    }
    let shown = chrome_slots::shown_dock_handles_in(docks, private);
    DockEdge::ALL
        .into_iter()
        .filter_map(|edge| {
            let rail = docks.rail(edge);
            let slot = SlotId::dock(edge);
            if rail.collapsed || chrome_slots::muted(slot) {
                return None;
            }
            let here: Vec<(u64, &DockPanel)> = shown
                .iter()
                .filter(|(at, _, _)| *at == edge)
                .map(|(_, handle, panel)| (*handle, panel))
                .collect();
            if here.is_empty() && !chrome_slots::contributed_in(slot, private) {
                return None;
            }
            let ids: Vec<&str> = here.iter().map(|(_, panel)| panel.id.as_ref()).collect();
            let order = rail.ordered(&ids);
            let active_id = rail.active_of(&ids);
            let (handles, panels): (Vec<u64>, Vec<DockPanel>) = order
                .iter()
                .filter_map(|id| here.iter().find(|(_, panel)| panel.id.as_ref() == *id))
                .map(|(handle, panel)| (*handle, (*panel).clone()))
                .unzip();
            let active = panels
                .iter()
                .position(|panel| Some(panel.id.as_ref()) == active_id)
                .unwrap_or(0);
            Some(RailPlan {
                edge,
                rect: None,
                panels,
                handles,
                active,
                slide: None,
            })
        })
        .collect()
}

pub fn sync_right_slide(
    window: &str,
    plans: &mut Vec<RailPlan>,
    docks: &Docks,
    instant_hide: bool,
    reduce_motion: bool,
    now: Instant,
) -> (Option<f32>, bool) {
    RIGHT_SLIDES.with(|slides| {
        let mut slides = slides.borrow_mut();
        let live_right = plans
            .iter()
            .find(|plan| plan.edge == DockEdge::Right)
            .cloned();
        let full_width = docks.rail(DockEdge::Right).size_or(DockEdge::Right) as f32;
        let moved_elsewhere = live_right.is_none()
            && slides
                .get(window)
                .and_then(|s| s.cached.as_ref())
                .is_some_and(|cached| {
                    cached.panels.iter().any(|old| {
                        plans
                            .iter()
                            .filter(|p| p.edge != DockEdge::Right)
                            .flat_map(|p| p.panels.iter())
                            .any(|other| other.id == old.id)
                    })
                });
        let force_instant = instant_hide || moved_elsewhere;
        let shown = live_right.is_some() && !force_instant;
        let state = slides
            .entry(window.to_owned())
            .or_insert_with(|| RightSlide {
                shown,
                from: if shown { 1.0 } else { 0.0 },
                to: if shown { 1.0 } else { 0.0 },
                started: now,
                span_ms: 0.0,
                width: full_width,
                cached: live_right.clone(),
            });
        if state.shown != shown {
            let instant = reduce_motion || (force_instant && !shown);
            let (at, _) = state.at(now);
            state.from = if instant {
                if shown { 1.0 } else { 0.0 }
            } else {
                at
            };
            state.to = if shown { 1.0 } else { 0.0 };
            state.started = now;
            state.span_ms = if instant { 0.0 } else { APPEAR_MS };
            state.shown = shown;
            if instant && !shown {
                state.cached = None;
            }
        }
        if let Some(right) = live_right {
            state.cached = Some(right);
            state.width = full_width;
        }
        let (appear, moving) = state.at(now);
        if !shown && !moving {
            state.cached = None;
        }
        if !shown
            && moving
            && !plans.iter().any(|p| p.edge == DockEdge::Right)
            && let Some(closing) = state.cached.clone()
        {
            plans.push(closing);
        }
        let gliding = moving || (appear > 0.0 && appear < 0.999);
        (gliding.then_some(appear), moving)
    })
}

pub fn reserve(
    plans: &mut [RailPlan],
    docks: &Docks,
    layout: &mut ChromeLayout,
    side_room: f32,
) -> Option<Rect> {
    reserve_with_right_appear(plans, docks, layout, side_room, None)
}

pub fn reserve_with_right_appear(
    plans: &mut [RailPlan],
    docks: &Docks,
    layout: &mut ChromeLayout,
    side_room: f32,
    right_appear: Option<f32>,
) -> Option<Rect> {
    let mut sizes = [0.0; 4];
    let mut sliding_right_width = None;
    for plan in plans.iter() {
        let size = docks.rail(plan.edge).size_or(plan.edge) as f32;
        if plan.edge == DockEdge::Right && right_appear.is_some() {
            sliding_right_width = Some(size);
        } else {
            sizes[edge_slot(plan.edge)] = size;
        }
    }
    let gap = layout.frame.split_gap.max(0.0);
    let animated_right = match (sliding_right_width, right_appear) {
        (Some(full_width), Some(appear)) if full_width.is_finite() && full_width > 0.0 => {
            ((full_width + gap) * appear.clamp(0.0, 1.0)).max(0.0)
        }
        _ => 0.0,
    };
    let (rects, side) = layout.reserve_docks_and_side_panels(sizes, side_room + animated_right);
    for plan in plans.iter_mut() {
        if plan.edge == DockEdge::Right
            && let Some(full_width) = sliding_right_width
        {
            let reveal = animated_right.min(side.map_or(0.0, |s| s.w));
            let clip_x = layout.card.right();
            plan.rect =
                (reveal > 0.0).then(|| Rect::new(clip_x, layout.card.y, reveal, layout.card.h));
            plan.slide = (reveal > 0.0).then_some((gap, full_width));
        } else {
            plan.rect = rects[edge_slot(plan.edge)];
            plan.slide = None;
        }
    }
    side.map(|s| {
        let rest_w = (s.w - animated_right).max(0.0);
        Rect::new(s.right() - rest_w, s.y, rest_w, s.h)
    })
    .filter(|s| s.w > 0.0)
}

fn edge_slot(edge: DockEdge) -> usize {
    DockEdge::ALL
        .iter()
        .position(|known| *known == edge)
        .unwrap_or(0)
}

#[derive(Clone, Copy)]
struct DockDrag {
    edge: DockEdge,
}

struct DragGhost;

impl Render for DragGhost {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
    }
}

fn dispatch(host: &Arc<dyn UiHost>, window: &WindowId, op: DockOp) {
    host.dispatch(Action::Dock {
        window: window.clone(),
        op,
    });
}

fn dragged_size(edge: DockEdge, event: &DragMoveEvent<DockDrag>) -> f32 {
    let bounds = event.bounds;
    let at = event.event.position;
    let extent = match edge {
        DockEdge::Left => at.x - bounds.left(),
        DockEdge::Right => bounds.right() - at.x,
        DockEdge::Top => at.y - bounds.top(),
        DockEdge::Bottom => bounds.bottom() - at.y,
    };
    crate::scale::points(extent)
}

fn splitter(edge: DockEdge, p: &Palette) -> AnyElement {
    let thin = px(SPLITTER);
    let base = crate::primitives::shapes::Divider::resize_handle(
        SharedString::from(format!("dock-splitter-{}", edge.as_str())),
        p,
    )
    .debug_selector(move || format!("dock-splitter-{}", edge.as_str()))
    .absolute();
    let placed = match edge {
        DockEdge::Left => base
            .top_0()
            .bottom_0()
            .right(-thin / 2.0)
            .w(thin)
            .cursor_col_resize(),
        DockEdge::Right => base
            .top_0()
            .bottom_0()
            .left(-thin / 2.0)
            .w(thin)
            .cursor_col_resize(),
        DockEdge::Top => base
            .left_0()
            .right_0()
            .bottom(-thin / 2.0)
            .h(thin)
            .cursor_row_resize(),
        DockEdge::Bottom => base
            .left_0()
            .right_0()
            .top(-thin / 2.0)
            .h(thin)
            .cursor_row_resize(),
    };
    placed
        .on_drag(DockDrag { edge }, |_, _, _, cx| cx.new(|_| DragGhost))
        .into_any_element()
}

fn header(plan: &RailPlan, host: &Arc<dyn UiHost>, window: &WindowId, p: &Palette) -> AnyElement {
    let edge = plan.edge;
    let close_host = Arc::clone(host);
    let close_window = window.clone();
    let close_id = SharedString::from(format!("dock-close-{}", edge.as_str()));
    let close_selector = close_id.clone();
    div()
        .flex_none()
        .h(px(HEADER))
        .flex()
        .flex_row()
        .items_center()
        .gap(px(space::XXS))
        .px(px(space::S))
        .border_b(px(crate::primitives::tokens::THICK_HAIRLINE))
        .border_color(p.divider)
        .child(
            div()
                .flex_1()
                .min_w_0()
                .flex()
                .flex_row()
                .items_center()
                .gap(px(space::XXS))
                .overflow_hidden()
                .children(plan.panels.iter().enumerate().map(|(index, panel)| {
                    let selected = index == plan.active;
                    let host = Arc::clone(host);
                    let window = window.clone();
                    let id = panel.id.clone();
                    let selector = format!("dock-tab-{}-{}", edge.as_str(), panel.id);
                    crate::primitives::list::ListRow::compact_tab(
                        SharedString::from(selector.clone()),
                        panel.title.clone(),
                        selected,
                        p,
                    )
                    .debug_selector(move || selector)
                    .on_click(move |_, _, _| {
                        dispatch(
                            &host,
                            &window,
                            DockOp::Activate {
                                edge,
                                panel: id.to_string(),
                            },
                        )
                    })
                })),
        )
        .child(
            div()
                .flex_none()
                .debug_selector(move || close_selector.to_string())
                .child(
                    CloseButton::new(close_id, p)
                        .tooltip("Close Side Panel")
                        .on_click(move |_, _, _| {
                            dispatch(&close_host, &close_window, DockOp::Collapse { edge });
                        }),
                ),
        )
        .into_any_element()
}

pub fn rail(
    plan: &RailPlan,
    host: &Arc<dyn UiHost>,
    window: &WindowId,
    p: &Palette,
    radius: f32,
) -> AnyElement {
    let edge = plan.edge;
    let resize_host = Arc::clone(host);
    let resize_window = window.clone();
    let body = plan.panels.get(plan.active).map(|panel| {
        plugin_surface::plugin_layer_cap(
            crate::window::overlay_layers::PLUGIN_OVERLAY_PRIORITY,
            crate::chrome_slots::Portal::new(panel.view.clone()).into_any_element(),
        )
    });
    let lit = plan.lit(crate::chrome_slots::highlighted());
    let show_header = !(plan.panels.len() == 1
        && plan
            .handles
            .first()
            .copied()
            .is_some_and(|id| !crate::chrome_slots::dock_has_header(id)));
    let card = plugin_surface::dock_card(
        SharedString::from(format!("dock-rail-glass-{}", edge.as_str())),
        radius,
        p,
        show_header.then(|| header(plan, host, window, p)),
        body,
    );
    let element = div()
        .id(SharedString::from(format!("dock-rail-{}", edge.as_str())))
        .debug_selector(move || format!("dock-rail-{}", edge.as_str()))
        .size_full()
        .relative()
        .on_drag_move(move |event: &DragMoveEvent<DockDrag>, _, cx: &mut App| {
            let drag = *event.drag(cx);
            if drag.edge != edge {
                return;
            }
            dispatch(
                &resize_host,
                &resize_window,
                DockOp::Resize {
                    edge,
                    size: dragged_size(edge, event),
                },
            );
        })
        .child(card)
        .child(splitter(edge, p))
        .into_any_element();
    match lit {
        Some(handle) => crate::chrome_slots::outlined(handle, true, element),
        None => element,
    }
}

pub fn placed(plan: &RailPlan, element: AnyElement) -> Option<AnyElement> {
    let rect = plan.rect?;
    if let Some((gap, full_width)) = plan.slide {
        return Some(
            div()
                .place_at(rect)
                .overflow_hidden()
                .child(
                    div()
                        .absolute()
                        .left(px(gap))
                        .top_0()
                        .w(px(full_width))
                        .h(px(rect.h))
                        .child(element),
                )
                .into_any_element(),
        );
    }
    Some(div().place_at(rect).child(element).into_any_element())
}

#[cfg(test)]
mod tests {
    use gpui::{AppContext, TestAppContext};

    use super::*;

    struct Blank;

    impl Render for Blank {
        fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
            div()
        }
    }

    #[gpui::test]
    fn hovering_a_dock_row_in_the_inspector_lights_up_its_live_rail(cx: &mut TestAppContext) {
        cx.update(|cx| {
            let panel = DockPanel {
                id: "p.chat".into(),
                title: "Chat".into(),
                owner: "plugin:p".into(),
                view: cx.new(|_| Blank).into(),
            };
            let handle = chrome_slots::register_dock_panel(DockEdge::Right, panel, cx);
            let row = chrome_slots::dock_panels(cx)[0].id;
            assert_eq!(
                row,
                handle.id(),
                "the Inspector row carries the dock handle"
            );
            let plans = plan(&Docks::default(), false);
            let rail = plans
                .iter()
                .find(|rail| rail.edge == DockEdge::Right)
                .expect("the right rail is planned");
            assert_eq!(rail.handles, vec![row]);
            assert_eq!(rail.lit(chrome_slots::highlighted()), None);
            assert!(chrome_slots::set_highlight(Some(row), cx));
            assert_eq!(rail.lit(chrome_slots::highlighted()), Some(row));
            assert_eq!(rail.lit(Some(row + 1)), None, "other rows leave it alone");
            assert!(chrome_slots::set_highlight(None, cx));
            assert!(handle.dispose(cx));
        });
    }

    #[gpui::test]
    fn right_dock_slides_in_and_out_over_the_base_duration(cx: &mut TestAppContext) {
        cx.update(|cx| {
            let t0 = Instant::now();
            let docks = Docks::default();
            let mut empty = plan(&docks, false);
            assert_eq!(
                sync_right_slide("w-dock-slide", &mut empty, &docks, false, false, t0),
                (None, false)
            );
            let panel = DockPanel {
                id: "arko-chat.right".into(),
                title: "Arko Chat".into(),
                owner: "plugin:arko-chat".into(),
                view: cx.new(|_| Blank).into(),
            };
            let handle =
                chrome_slots::register_dock_panel_with_header(DockEdge::Right, panel, false, cx);
            assert!(!chrome_slots::dock_has_header(handle.id()));
            let mut opening = plan(&docks, false);
            let (appear, moving) =
                sync_right_slide("w-dock-slide", &mut opening, &docks, false, false, t0);
            assert_eq!(appear, Some(0.0));
            assert!(moving);
            let t_mid = t0 + std::time::Duration::from_millis(75);
            let (mid, moving) =
                sync_right_slide("w-dock-slide", &mut opening, &docks, false, false, t_mid);
            assert!(moving);
            assert!(mid.is_some_and(|v| v > 0.4 && v < 1.0));
            let t_open = t0 + std::time::Duration::from_millis(400);
            let (settled, moving) =
                sync_right_slide("w-dock-slide", &mut opening, &docks, false, false, t_open);
            assert_eq!((settled, moving), (None, false));
            assert!(handle.dispose(cx));
            let mut closing = plan(&docks, false);
            assert!(closing.is_empty());
            let (closing_at, moving) =
                sync_right_slide("w-dock-slide", &mut closing, &docks, false, false, t_open);
            assert!(moving);
            assert_eq!(closing_at, Some(1.0));
            assert_eq!(closing.len(), 1);
            let t_done = t_open + std::time::Duration::from_millis(400);
            let mut done = plan(&docks, false);
            assert_eq!(
                sync_right_slide("w-dock-slide", &mut done, &docks, false, false, t_done),
                (None, false)
            );
            assert!(done.is_empty());
        });
    }
}
