use arko_state::ids::IdGen;
use arko_state::persistence::session::{LoadOptions, SessionData};
use arko_state::{BrowserState, BrowserStore};

pub(crate) fn fresh_store(ids: IdGen) -> BrowserStore {
    BrowserStore::in_memory(
        BrowserState::from_session(
            SessionData::fresh(LoadOptions::default()),
            1_795_000_000_000,
        ),
        ids,
    )
}
