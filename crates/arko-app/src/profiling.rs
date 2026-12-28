use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use gpui::App;
use serde_json::{Map, Value};

use crate::platform::profiling as platform;

pub fn start(data_dir: &Path) {
    attach_main_loop();
    let mode = arko_profile::Mode::from_env(std::env::var(arko_profile::ENV).ok().as_deref());
    if !arko_profile::start(mode, Some(data_dir)) {
        return;
    }
    arko_profile::set_telemetry(
        Arc::new(|| crate::counted::token().map(|consent| consent.epoch().to_owned())),
        Arc::new(submit),
    );
    arko_profile::set_action_in_flight(action_in_flight);
}

fn attach_main_loop() {
    if let Some(hooks) = arko_profile::host_main_loop_hooks() {
        gpui::main_loop::observe_main_loop(gpui::main_loop::MainLoopObserver {
            woke: hooks.woke,
            waiting: hooks.waiting,
        });
    }
}

pub fn action_in_flight() -> &'static str {
    arko_telemetry::journeys::in_flight(arko_telemetry::ids::now_ms()).unwrap_or(
        if crate::launch_journey::watching_pages() {
            "launch"
        } else {
            "none"
        },
    )
}

pub fn input_wait(event_uptime: f64, now_uptime: f64) -> Option<Duration> {
    (event_uptime > 0.0 && now_uptime >= event_uptime)
        .then(|| Duration::try_from_secs_f64(now_uptime - event_uptime).ok())
        .flatten()
}

pub fn take_freeze_raw(fields: &mut Map<String, Value>) -> Map<String, Value> {
    let mut raw = Map::new();
    for key in arko_profile::FREEZE_RAW_FIELDS {
        if let Some(value) = fields.remove(key) {
            raw.insert(key.to_owned(), value);
        }
    }
    raw
}

pub fn freeze_sends_now(fields: &Map<String, Value>) -> bool {
    fields.get("freeze_ongoing").and_then(Value::as_bool) == Some(true)
}

fn is_urgent(event: &str) -> bool {
    matches!(
        event,
        arko_profile::expect::STUCK_EVENT
            | arko_profile::expect::GATE_EVENT
            | arko_profile::expect::FRUSTRATION_EVENT
    )
}

fn submit(event: &'static str, mut fields: Map<String, Value>, epoch: &str) {
    let Some(gathered) = arko_telemetry::Consent::from_epoch(epoch) else {
        return;
    };
    if !arko_telemetry::still_valid(Some(&gathered)) {
        return;
    }
    if is_urgent(event) {
        arko_telemetry::capture_urgent_for(event, fields, &gathered);
        return;
    }
    match event {
        "app_freeze" => {
            let sends_now = freeze_sends_now(&fields);
            crate::telemetry_events::freeze_context(&mut fields);
            let raw = take_freeze_raw(&mut fields);
            if sends_now {
                arko_telemetry::capture_raw_now_for(event, fields, raw, Some(&gathered));
            } else {
                arko_telemetry::capture_raw_for(event, fields, raw, Some(&gathered));
            }
            return;
        }
        "perf_omnibox" => fields.extend(crate::telemetry_events::take_search_suggests(Some(
            &gathered,
        ))),
        _ => {}
    }
    arko_telemetry::capture_for(event, fields, Some(&gathered));
}

pub fn observe_keys(cx: &mut App) {
    platform::watch_app_active(cx.background_executor());
    if !arko_profile::ENABLED {
        return;
    }
    platform::watch_input_waits();
    cx.intercept_keystrokes(|_, window, _| {
        arko_profile::keystroke_began();
        arko_profile::note_window_input(window.window_handle().window_id().as_u64());
    })
    .detach();
    cx.observe_keystrokes(|event, _, _| {
        arko_profile::keystroke_handled(event.action.as_ref().map(|action| action.name()));
    })
    .detach();
}

pub fn stop() {
    arko_profile::stop();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_input_waits_from_its_event_time_until_the_main_thread_takes_it() {
        assert_eq!(input_wait(100.0, 100.25), Some(Duration::from_millis(250)));
        assert_eq!(input_wait(100.0, 100.0), Some(Duration::ZERO));
        assert_eq!(input_wait(100.5, 100.0), None);
        assert_eq!(input_wait(0.0, 100.0), None);
    }

    #[test]
    fn only_a_freeze_still_running_is_sent_at_once() {
        let event = |us, ongoing| {
            arko_profile::report::freeze_event(
                &arko_profile::Hang {
                    at_ns: 1,
                    us,
                    ongoing,
                    ..arko_profile::Hang::default()
                },
                Duration::from_secs(60),
            )
        };
        assert!(freeze_sends_now(&event(10_000_000, true)));
        assert!(!freeze_sends_now(&event(600_000, false)));
    }

    #[test]
    fn only_rare_stalls_take_the_urgent_path_never_frame_pacing_reports() {
        for event in [
            arko_profile::expect::STUCK_EVENT,
            arko_profile::expect::GATE_EVENT,
            arko_profile::expect::FRUSTRATION_EVENT,
        ] {
            assert!(is_urgent(event), "{event}");
        }
        for event in [
            arko_profile::report::FPS_EVENT,
            arko_profile::report::SLOW_FRAME_EVENT,
            arko_profile::report::FREEZE_EVENT,
            arko_profile::report::PERF_EVENT,
        ] {
            assert!(!is_urgent(event), "{event}");
        }
    }

    #[test]
    fn a_freeze_sends_its_frames_beside_its_properties_not_among_them() {
        let mut fields = Map::new();
        fields.insert("freeze_ms".into(), 500.into());
        fields.insert("freeze_frames".into(), "A100 s300".into());
        fields.insert("freeze_images".into(), serde_json::json!([]));
        fields.insert("freeze_system_cache".into(), Value::Null);
        let raw = take_freeze_raw(&mut fields);
        assert_eq!(fields.keys().collect::<Vec<_>>(), ["freeze_ms"]);
        assert_eq!(
            raw.keys().collect::<Vec<_>>(),
            ["freeze_frames", "freeze_images", "freeze_system_cache"]
        );
        assert_eq!(raw["freeze_frames"], "A100 s300");
    }

    #[test]
    fn the_journey_in_flight_names_the_latest_one_begun() {
        let _started = crate::telemetry::test_client::start(true);
        arko_telemetry::journeys::clear();
        let now = arko_telemetry::ids::now_ms();
        arko_telemetry::journeys::begin_navigate("t", now - 10);
        assert_eq!(action_in_flight(), "navigate");
        arko_telemetry::journeys::begin_switch("u", now - 5, now - 5);
        assert_eq!(action_in_flight(), "switchTab");
        arko_telemetry::journeys::clear();
    }
}
