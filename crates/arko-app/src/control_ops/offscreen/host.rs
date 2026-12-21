use arko_engine::{EngineTabId, EngineWindowId};

pub(crate) fn host_page(
    _: &std::sync::Arc<dyn arko_engine::BrowserEngine>,
    _: EngineWindowId,
    _: EngineTabId,
) {
}
