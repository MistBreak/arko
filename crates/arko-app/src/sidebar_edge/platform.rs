use arko_ui::sidebar::edge_peek::SidebarEdgeWatch;

pub fn watch(
    _window: &gpui::Window,
    _window_id: arko_state::WindowId,
    _watch: Option<(
        SidebarEdgeWatch,
        arko_ui::sidebar::edge_peek::SidebarEdgeSink,
    )>,
    _background: bool,
) {
}
