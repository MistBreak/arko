use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use arko_engine::{EngineEvent, EngineTabId, TabInfo};
use arko_state::actions::Action;
use arko_state::windows::ToastKind;
use arko_state::{TabId, WindowId};
use serde_json::Value;

use crate::coordinator::AppCoordinator;

const STUCK_MULTI_TAB_FOR: Duration = Duration::from_secs(18);
const RELOAD_STUCK_FOR: Duration = Duration::from_secs(12);
const AUTO_RESET_COOLDOWN: Duration = Duration::from_secs(90);
const MANUAL_RESET_DEBOUNCE: Duration = Duration::from_secs(2);
const RESPAWN_SETTLE: Duration = Duration::from_millis(120);
const RESET_TOAST_MESSAGE: &str = "Network connections reset";

type Terminator = Arc<dyn Fn(Option<i32>) -> bool + Send + Sync>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ResetReason {
    ManualCommand,
    AutoStuckTabs,
    AutoStuckReload,
}

#[derive(Clone, Debug)]
struct UncommittedLoad {
    url: String,
    started_at: Instant,
    reloads: u32,
}

#[derive(Default)]
pub(crate) struct NetworkRecoveryBook {
    uncommitted: HashMap<EngineTabId, UncommittedLoad>,
    last_web_commit: Option<Instant>,
    last_auto_reset: Option<Instant>,
    last_manual_reset: Option<Instant>,
    resetting: bool,
    watch_generation: u64,
    terminator: Option<Terminator>,
}

impl NetworkRecoveryBook {
    #[cfg(test)]
    pub(crate) fn set_terminator(
        &mut self,
        terminator: impl Fn(Option<i32>) -> bool + Send + Sync + 'static,
    ) {
        self.terminator = Some(Arc::new(terminator));
    }
}

fn web_navigation_url(url: &str) -> Option<String> {
    if url.is_empty()
        || arko_state::tabs::is_blank_address(url)
        || !arko_state::engines::is_web_page_url(url)
    {
        return None;
    }
    let target = arko_state::omnibox::url::to_engine_url(url);
    (!target.is_empty() && arko_state::engines::is_web_page_url(&target)).then_some(target)
}

fn is_uncommitted_info(info: &TabInfo) -> bool {
    info.committed_document_count <= 0
        || info.committed_url.is_empty()
        || arko_state::tabs::is_blank_address(&info.committed_url)
}

fn network_service_pid_from_tasks(reply: &Value) -> Option<i32> {
    let tasks = reply.get("tasks")?.as_array()?;
    for task in tasks {
        if task.get("type").and_then(Value::as_str) != Some("utility") {
            continue;
        }
        let matches_title = task.get("title").and_then(Value::as_str).is_some_and(|t| {
            t.contains("Network Service") || t.contains("network.mojom.NetworkService")
        });
        if !matches_title {
            continue;
        }
        if let Some(pid) = task
            .get("pid")
            .and_then(Value::as_i64)
            .and_then(|pid| i32::try_from(pid).ok())
            .filter(|pid| *pid > 1)
        {
            return Some(pid);
        }
    }
    None
}

impl AppCoordinator {
    fn uncommitted_web_target(&self, engine_tab: EngineTabId) -> Option<String> {
        let info = self.engine().and_then(|e| e.tab_info(engine_tab).ok());
        if let Some(info) = &info
            && !is_uncommitted_info(info)
        {
            return None;
        }
        let listed_url = self.state_tab(engine_tab).and_then(|tab| {
            self.store.read(|state| {
                state.tab(tab.as_str()).map(|listed| {
                    listed
                        .live
                        .navigation
                        .as_deref()
                        .filter(|u| !u.is_empty())
                        .unwrap_or(&listed.url)
                        .to_owned()
                })
            })
        });
        listed_url
            .as_deref()
            .and_then(web_navigation_url)
            .or_else(|| info.as_ref().and_then(|info| web_navigation_url(&info.url)))
    }

    pub(crate) fn note_network_recovery_event(&self, event: &EngineEvent) {
        let now = self.clock_now();
        match event {
            EngineEvent::LoadingChanged { tab, loading: true } => {
                let Some(url) = self.uncommitted_web_target(*tab) else {
                    self.bridge.lock().network_recovery.uncommitted.remove(tab);
                    return;
                };
                let due_watch = {
                    let mut bridge = self.bridge.lock();
                    let book = &mut bridge.network_recovery;
                    match book.uncommitted.get_mut(tab) {
                        Some(existing) if existing.url == url => {}
                        _ => {
                            book.uncommitted.insert(
                                *tab,
                                UncommittedLoad {
                                    url,
                                    started_at: now,
                                    reloads: 0,
                                },
                            );
                        }
                    }
                    if book.uncommitted.len() >= 2 && !book.resetting {
                        let mut starts: Vec<Instant> = book
                            .uncommitted
                            .values()
                            .map(|load| load.started_at)
                            .collect();
                        starts.sort_unstable();
                        book.watch_generation = book.watch_generation.wrapping_add(1);
                        Some((starts[1] + STUCK_MULTI_TAB_FOR, book.watch_generation))
                    } else {
                        None
                    }
                };
                if let Some((due, generation)) = due_watch {
                    self.arm_stuck_navigation_watch(due, generation);
                }
            }
            EngineEvent::DocumentCommitted { tab } => {
                let web_committed = self
                    .engine()
                    .and_then(|e| e.tab_info(*tab).ok())
                    .is_some_and(|info| {
                        web_navigation_url(&info.committed_url).is_some()
                            || web_navigation_url(&info.url).is_some()
                    });
                let mut bridge = self.bridge.lock();
                let removed = bridge.network_recovery.uncommitted.remove(tab).is_some();
                if web_committed || removed {
                    bridge.network_recovery.last_web_commit = Some(now);
                }
            }
            EngineEvent::LoadingChanged {
                tab,
                loading: false,
            } => {
                let web_committed = self
                    .engine()
                    .and_then(|e| e.tab_info(*tab).ok())
                    .is_some_and(|info| {
                        !is_uncommitted_info(&info)
                            && (web_navigation_url(&info.committed_url).is_some()
                                || web_navigation_url(&info.url).is_some())
                    });
                let mut bridge = self.bridge.lock();
                bridge.network_recovery.uncommitted.remove(tab);
                if web_committed {
                    bridge.network_recovery.last_web_commit = Some(now);
                }
            }
            EngineEvent::LoadFailed { tab, .. }
            | EngineEvent::RendererGone { tab, .. }
            | EngineEvent::TabWillClose { tab }
            | EngineEvent::TabRemoved { tab, .. } => {
                self.bridge.lock().network_recovery.uncommitted.remove(tab);
            }
            _ => {}
        }
    }

    fn arm_stuck_navigation_watch(&self, due: Instant, generation: u64) {
        let clock = self.clock();
        let me = self.weak();
        self.spawn_under(crate::counted::token(), async move {
            if clock
                .sleep_until("arko-network-recovery", due)
                .await
                .is_err()
            {
                return;
            }
            let Some(me) = me.upgrade() else {
                return;
            };
            me.check_stuck_navigations(generation);
        });
    }

    fn check_stuck_navigations(&self, generation: u64) {
        let tracked: Vec<EngineTabId> = {
            let bridge = self.bridge.lock();
            if bridge.network_recovery.watch_generation != generation
                || bridge.network_recovery.resetting
            {
                return;
            }
            bridge
                .network_recovery
                .uncommitted
                .keys()
                .copied()
                .collect()
        };
        let mut live_targets = HashMap::new();
        for engine_tab in tracked {
            let still_loading = self
                .state_tab(engine_tab)
                .and_then(|tab| {
                    self.store
                        .read(|state| state.tab(tab.as_str()).map(|t| t.live.loading))
                })
                .unwrap_or(false);
            if still_loading && let Some(url) = self.uncommitted_web_target(engine_tab) {
                live_targets.insert(engine_tab, url);
            }
        }
        let now = self.clock_now();
        let should_reset = {
            let mut bridge = self.bridge.lock();
            let book = &mut bridge.network_recovery;
            if book.watch_generation != generation || book.resetting {
                return;
            }
            book.uncommitted
                .retain(|tab, load| live_targets.get(tab).is_some_and(|url| url == &load.url));
            let stuck_count = book
                .uncommitted
                .values()
                .filter(|load| {
                    now.saturating_duration_since(load.started_at) >= STUCK_MULTI_TAB_FOR
                })
                .count();
            let no_recent_commit = book
                .last_web_commit
                .is_none_or(|at| now.saturating_duration_since(at) >= STUCK_MULTI_TAB_FOR);
            let cooled_down = book
                .last_auto_reset
                .is_none_or(|at| now.saturating_duration_since(at) >= AUTO_RESET_COOLDOWN);
            stuck_count >= 2 && no_recent_commit && cooled_down
        };
        if should_reset {
            self.start_network_reset(ResetReason::AutoStuckTabs, None);
        }
    }

    pub(crate) fn note_reload_on_stuck_tab(&self, tab: &TabId, engine_tab: EngineTabId) -> bool {
        let Some(url) = self.uncommitted_web_target(engine_tab) else {
            return false;
        };
        let window = self.store.read(|state| {
            state
                .tab(tab.as_str())
                .map(|listed| listed.window_id.clone())
        });
        let now = self.clock_now();
        let should_reset = {
            let mut bridge = self.bridge.lock();
            let book = &mut bridge.network_recovery;
            if book.resetting {
                return false;
            }
            let cooled_down = book
                .last_auto_reset
                .is_none_or(|at| now.saturating_duration_since(at) >= AUTO_RESET_COOLDOWN);
            if !cooled_down {
                return false;
            }
            let total_uncommitted = book.uncommitted.len();
            let Some(load) = book.uncommitted.get_mut(&engine_tab) else {
                return false;
            };
            if load.url != url || now.saturating_duration_since(load.started_at) < RELOAD_STUCK_FOR
            {
                return false;
            }
            load.reloads = load.reloads.saturating_add(1);
            load.reloads >= 2 || total_uncommitted >= 2
        };
        if should_reset {
            self.start_network_reset(ResetReason::AutoStuckReload, window);
            return true;
        }
        false
    }

    pub(crate) fn reset_network_connections(&self, window: Option<WindowId>) {
        self.start_network_reset(ResetReason::ManualCommand, window);
    }

    fn collect_stuck_web_tabs(&self) -> Vec<(EngineTabId, String)> {
        let state = self.store.snapshot();
        let bound: Vec<(TabId, EngineTabId)> = self
            .bridge
            .lock()
            .tabs
            .iter()
            .map(|(tab, engine_tab)| (tab.clone(), *engine_tab))
            .collect();
        let engine = self.engine();
        let mut stuck = Vec::new();
        for (tab, engine_tab) in bound {
            let state_loading = state
                .tab(tab.as_str())
                .is_some_and(|listed| listed.live.loading || listed.live.navigation.is_some());
            let engine_loading = engine
                .as_ref()
                .and_then(|e| e.tab_info(engine_tab).ok())
                .is_some_and(|info| info.loading);
            if (state_loading || engine_loading)
                && let Some(url) = self.uncommitted_web_target(engine_tab)
            {
                stuck.push((engine_tab, url));
            }
        }
        stuck
    }

    fn start_network_reset(&self, reason: ResetReason, window: Option<WindowId>) {
        let Some(engine) = self.engine() else {
            return;
        };
        let now = self.clock_now();
        let terminator =
            {
                let mut bridge = self.bridge.lock();
                let book = &mut bridge.network_recovery;
                if book.resetting {
                    return;
                }
                match reason {
                    ResetReason::ManualCommand => {
                        if book.last_manual_reset.is_some_and(|at| {
                            now.saturating_duration_since(at) < MANUAL_RESET_DEBOUNCE
                        }) {
                            return;
                        }
                        book.last_manual_reset = Some(now);
                    }
                    ResetReason::AutoStuckTabs | ResetReason::AutoStuckReload => {
                        if book.last_auto_reset.is_some_and(|at| {
                            now.saturating_duration_since(at) < AUTO_RESET_COOLDOWN
                        }) {
                            return;
                        }
                        book.last_auto_reset = Some(now);
                    }
                }
                book.resetting = true;
                book.terminator.clone()
            };
        match reason {
            ResetReason::ManualCommand => {
                arko_telemetry::counts::count("network_reset_commands");
            }
            ResetReason::AutoStuckTabs | ResetReason::AutoStuckReload => {
                arko_telemetry::counts::count("network_service_auto_resets");
            }
        }
        let stuck_before = self.collect_stuck_web_tabs();
        let tasks_reply = engine.call_service("ac_tasks_list", "", "{}");
        let clock = self.clock();
        let me = self.weak();
        self.spawn_under(crate::counted::token(), async move {
            let hint_pid = tasks_reply
                .await
                .ok()
                .as_ref()
                .and_then(network_service_pid_from_tasks);
            let terminated = match &terminator {
                Some(run) => run(hint_pid),
                None => crate::child_cpu::terminate_network_service(hint_pid),
            };
            if terminated {
                arko_telemetry::counts::count("network_service_restarts");
            }
            if (terminated || reason == ResetReason::ManualCommand)
                && clock
                    .sleep("arko-network-respawn", RESPAWN_SETTLE)
                    .await
                    .is_err()
            {
                if let Some(me) = me.upgrade() {
                    me.bridge.lock().network_recovery.resetting = false;
                }
                return;
            }
            let Some(me) = me.upgrade() else {
                return;
            };
            me.finish_network_reset(reason, window, terminated, stuck_before);
        });
    }

    fn finish_network_reset(
        &self,
        reason: ResetReason,
        window: Option<WindowId>,
        terminated: bool,
        stuck_before: Vec<(EngineTabId, String)>,
    ) {
        let now = self.clock_now();
        {
            let mut bridge = self.bridge.lock();
            let book = &mut bridge.network_recovery;
            book.resetting = false;
            for load in book.uncommitted.values_mut() {
                load.started_at = now;
                load.reloads = 0;
            }
        }
        if (terminated || reason == ResetReason::ManualCommand)
            && let Some(engine) = self.engine()
        {
            let mut targets = stuck_before;
            for extra in self.collect_stuck_web_tabs() {
                if !targets.iter().any(|(tab, _)| *tab == extra.0) {
                    targets.push(extra);
                }
            }
            for (engine_tab, url) in targets {
                if self.state_tab(engine_tab).is_some()
                    && self.uncommitted_web_target(engine_tab).is_some()
                {
                    let _ = engine.load_url(engine_tab, &url, false);
                }
            }
        }
        if terminated || reason == ResetReason::ManualCommand {
            let state = self.store.snapshot();
            let target_window = window
                .filter(|id| state.window(id.as_str()).is_some())
                .or_else(|| {
                    crate::gpu_access::browser_windows(&state)
                        .into_iter()
                        .next()
                });
            if let Some(target_window) = target_window {
                let toast = arko_ui::popovers::toast::toast(
                    arko_ui::i18n::t(RESET_TOAST_MESSAGE),
                    ToastKind::Info,
                    None,
                    arko_state::store::now_ms(),
                );
                self.dispatch_quietly(Action::PushToast {
                    window: target_window,
                    toast,
                });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicI32, AtomicUsize, Ordering};

    use arko_engine::mock::MockCall;
    use arko_engine::{BrowserEngine, MockBrowserEngine, TabCommand};
    use arko_state::actions::NewTab;
    use arko_state::ids::IdGen;
    use serde_json::json;

    use super::*;

    #[test]
    fn tasks_list_finds_only_a_positive_network_service_utility_pid() {
        let reply = json!({
            "tasks": [
                {"type": "browser", "title": "Browser", "pid": 100},
                {"type": "gpu", "title": "GPU Process", "pid": 101},
                {"type": "utility", "title": "Utility: Audio Service", "pid": 102},
                {"type": "utility", "title": "Utility: Network Service", "pid": 103}
            ]
        });
        assert_eq!(network_service_pid_from_tasks(&reply), Some(103));
        let bad = json!({
            "tasks": [
                {"type": "renderer", "title": "Tab: Network Service", "pid": 200},
                {"type": "utility", "title": "Utility: Network Service", "pid": 1}
            ]
        });
        assert_eq!(network_service_pid_from_tasks(&bad), None);
    }

    #[test]
    fn web_navigation_url_accepts_only_http_and_https_pages() {
        assert_eq!(
            web_navigation_url("https://baidu.com").as_deref(),
            Some("https://baidu.com")
        );
        assert_eq!(
            web_navigation_url("http://zhipin.com/web/geek").as_deref(),
            Some("http://zhipin.com/web/geek")
        );
        assert_eq!(web_navigation_url(""), None);
        assert_eq!(web_navigation_url("about:blank"), None);
        assert_eq!(web_navigation_url("chrome://settings"), None);
        assert_eq!(web_navigation_url("arko://newtab"), None);
    }

    type TestWorld = (
        Arc<AppCoordinator>,
        Arc<MockBrowserEngine>,
        Arc<AtomicUsize>,
        Arc<AtomicUsize>,
        Arc<AtomicI32>,
        WindowId,
    );

    fn setup_world() -> TestWorld {
        let store = Arc::new(crate::test_fixtures::fresh_store(IdGen::with_launch(
            "network-recovery",
        )));
        let mock = Arc::new(MockBrowserEngine::started());
        let last_pid = Arc::new(AtomicI32::new(0));
        mock.set_service_handler("ac_tasks_list", |_, _| {
            Ok(json!({
                "tasks": [
                    {"type": "utility", "title": "Utility: Network Service", "pid": 4242}
                ]
            }))
        });
        let start = Instant::now();
        let elapsed_ms = Arc::new(AtomicUsize::new(0));
        let reading = elapsed_ms.clone();
        let engine: Arc<dyn BrowserEngine> = mock.clone();
        let app = AppCoordinator::new(store, engine, crate::CoordinatorConfig::default());
        app.clock()
            .set(move || start + Duration::from_millis(reading.load(Ordering::Relaxed) as u64));
        let restarts = Arc::new(AtomicUsize::new(0));
        {
            let restarts = restarts.clone();
            let recorded_pid = last_pid.clone();
            app.bridge
                .lock()
                .network_recovery
                .set_terminator(move |pid| {
                    recorded_pid.store(pid.unwrap_or(-1), Ordering::Relaxed);
                    restarts.fetch_add(1, Ordering::Relaxed);
                    true
                });
        }
        app.start();
        app.pump();
        let window = app.focused_window().expect("window");
        (app, mock, elapsed_ms, restarts, last_pid, window)
    }

    fn advance(app: &AppCoordinator, elapsed_ms: &AtomicUsize, add: Duration) {
        elapsed_ms.fetch_add(add.as_millis() as usize, Ordering::Relaxed);
        app.clock().moved();
        app.poll_parked();
        app.pump();
        app.poll_parked();
        app.pump();
    }

    fn open_uncommitted_tab(
        app: &AppCoordinator,
        mock: &MockBrowserEngine,
        window: &WindowId,
        url: &str,
    ) -> (TabId, EngineTabId) {
        let tab = app
            .dispatch_action(Action::NewTab {
                window: window.clone(),
                tab: NewTab {
                    url: Some(url.to_owned()),
                    ..NewTab::default()
                },
            })
            .expect("new tab")
            .tab
            .expect("tab id");
        app.pump();
        let engine_tab = app.engine_tab(&tab).expect("engine tab");
        mock.set_pending_page(engine_tab, url, true)
            .expect("pending");
        mock.stall_tab_loads(engine_tab, true);
        mock.emit(EngineEvent::LoadingChanged {
            tab: engine_tab,
            loading: true,
        });
        app.pump();
        (tab, engine_tab)
    }

    #[test]
    fn two_uncommitted_tabs_stuck_beyond_threshold_restart_network_service_and_reload() {
        let _scope = crate::control_scope::ControlScope::isolated();
        let (app, mock, elapsed_ms, restarts, last_pid, window) = setup_world();
        let (_, first_engine) = open_uncommitted_tab(&app, &mock, &window, "https://baidu.com/");
        let (_, second_engine) = open_uncommitted_tab(&app, &mock, &window, "https://google.com/");
        mock.take_calls();

        advance(&app, &elapsed_ms, Duration::from_secs(17));
        assert_eq!(restarts.load(Ordering::Relaxed), 0);

        advance(&app, &elapsed_ms, Duration::from_secs(2));
        advance(&app, &elapsed_ms, RESPAWN_SETTLE);

        assert_eq!(restarts.load(Ordering::Relaxed), 1);
        assert_eq!(last_pid.load(Ordering::Relaxed), 4242);
        let calls = mock.take_calls();
        assert!(calls.iter().any(|call| matches!(
            call,
            MockCall::Tab(t, TabCommand::LoadUrl { url, .. })
                if *t == first_engine && url == "https://baidu.com/"
        )));
        assert!(calls.iter().any(|call| matches!(
            call,
            MockCall::Tab(t, TabCommand::LoadUrl { url, .. })
                if *t == second_engine && url == "https://google.com/"
        )));
    }

    #[test]
    fn a_single_slow_tab_does_not_auto_restart_unless_reloaded_twice_while_stuck() {
        let _scope = crate::control_scope::ControlScope::isolated();
        let (app, mock, elapsed_ms, restarts, _, window) = setup_world();
        let (slow_tab, slow_engine) =
            open_uncommitted_tab(&app, &mock, &window, "https://zhipin.com/web/geek");
        advance(&app, &elapsed_ms, Duration::from_secs(30));
        assert_eq!(restarts.load(Ordering::Relaxed), 0);

        mock.set_pending_page(slow_engine, "https://zhipin.com/web/geek", true)
            .expect("pending");
        arko_ui::UiHost::send(&*app, arko_ui::HostCommand::Reload(slow_tab.clone(), false));
        app.pump();
        assert_eq!(restarts.load(Ordering::Relaxed), 0);

        mock.set_pending_page(slow_engine, "https://zhipin.com/web/geek", true)
            .expect("pending");
        mock.take_calls();
        arko_ui::UiHost::send(&*app, arko_ui::HostCommand::Reload(slow_tab, false));
        app.pump();
        advance(&app, &elapsed_ms, RESPAWN_SETTLE);

        assert_eq!(restarts.load(Ordering::Relaxed), 1);
        assert!(mock.take_calls().iter().any(|call| matches!(
            call,
            MockCall::Tab(t, TabCommand::LoadUrl { url, .. })
                if *t == slow_engine && url == "https://zhipin.com/web/geek"
        )));
    }

    #[test]
    fn manual_reset_network_command_reloads_uncommitted_tabs_and_shows_a_toast() {
        let _scope = crate::control_scope::ControlScope::isolated();
        let (app, mock, elapsed_ms, restarts, last_pid, window) = setup_world();
        let (_, stuck_engine) = open_uncommitted_tab(&app, &mock, &window, "https://baidu.com/");
        mock.take_calls();

        app.run_menu_command("resetNetwork", None)
            .expect("resetNetwork runs");
        app.pump();
        advance(&app, &elapsed_ms, RESPAWN_SETTLE);

        assert_eq!(restarts.load(Ordering::Relaxed), 1);
        assert_eq!(last_pid.load(Ordering::Relaxed), 4242);
        assert!(mock.take_calls().iter().any(|call| matches!(
            call,
            MockCall::Tab(t, TabCommand::LoadUrl { url, .. })
                if *t == stuck_engine && url == "https://baidu.com/"
        )));
        let toasts = &app.store().snapshot().windows[&window].chrome.toasts;
        assert!(
            toasts
                .iter()
                .any(|toast| toast.message == RESET_TOAST_MESSAGE),
            "{toasts:?}"
        );

        app.run_menu_command("resetNetwork", None)
            .expect("debounced resetNetwork still succeeds");
        app.pump();
        assert_eq!(restarts.load(Ordering::Relaxed), 1);
    }
}
