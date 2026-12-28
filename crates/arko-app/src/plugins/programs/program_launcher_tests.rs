use crate::plugins::programs::{CURRENT, Cause, link_target, tests::*, withdraw, withdraw_all_but};
use std::collections::BTreeSet;

#[test]
fn both_path_orders_reach_arkos_own_launcher() {
    use launcher_fixtures::{executable, installed_stub, runtime};
    let _started = crate::telemetry::test_client::start_isolated(true);
    let counted = || {
        arko_telemetry::counts::take(arko_telemetry::consent_now().as_ref())
            .get("plugin_programs_left_to_arko_launcher")
            .and_then(serde_json::Value::as_u64)
            .unwrap_or(0)
    };
    counted();
    let mut s = scratch();
    let in_bin = |s: &Scratch| std::fs::symlink_metadata(bin_entry(s, "arko")).is_ok();
    let managed = |s: &Scratch| {
        std::fs::read_to_string(s.places.plugin_store("cli").join(CURRENT).join("bin/arko"))
            .unwrap()
    };
    install_version(&s, "cli", "0.9.0", &["arko"]).unwrap();
    assert!(run_from_path(&s, "arko").contains("arko 0.9.0"));
    assert_eq!(
        counted(),
        0,
        "with no launcher of its own the plugin's arko is linked"
    );
    let system = s.root.join("system");
    let launch = runtime(&s.root.join("usr"));
    crate::test_folders::create_dir_all(&system).unwrap();
    std::os::unix::fs::symlink(&launch, system.join("arko")).unwrap();
    let isolated = install_version(&s, "cli", "0.9.1", &["arko"]).unwrap();
    assert!(isolated.refused.is_empty());
    assert!(run_from_path(&s, "arko").contains("arko 0.9.1"));
    s.places.confined = None;
    let left = install_version(&s, "cli", "1.0.0", &["arko"]).unwrap();
    assert_eq!(left.linked, vec!["arko".to_owned()]);
    assert!(left.refused.is_empty(), "{:?}", left.refused);
    assert_eq!(
        std::fs::canonicalize(bin_entry(&s, "arko")).unwrap(),
        launch
    );
    assert!(managed(&s).contains("arko 1.0.0"));
    assert_eq!(counted(), 1);
    std::fs::remove_file(system.join("arko")).unwrap();
    std::fs::remove_file(&launch).unwrap();
    let launch = runtime(&s.root.join("new-prefix"));
    executable(
        &system.join("arko"),
        &installed_stub(&s.root.join("new-prefix")),
    );
    let stub = install_version(&s, "cli", "1.1.0", &["arko"]).unwrap();
    assert_eq!(stub.linked, vec!["arko".to_owned()]);
    assert_eq!(
        std::fs::canonicalize(bin_entry(&s, "arko")).unwrap(),
        launch
    );
    assert!(managed(&s).contains("arko 1.1.0"));
    withdraw_all_but(
        &BTreeSet::new(),
        &s.places,
        &BTreeSet::from(["cli".to_owned()]),
    );
    assert!(!in_bin(&s));
    assert!(link_target(&s.places.plugin_store("cli").join(CURRENT)).is_none());
    assert!(std::fs::symlink_metadata(s.browser_launcher("cli")).is_err());
    assert!(s.places.plugin_store("cli").join(&stub.version).is_dir());
    withdraw("cli", &s.places, false);
    assert!(!in_bin(&s));
    write_script(
        &bin_entry(&s, "arko"),
        "someone else's arko in the bin folder",
    );
    let taken = install_version(&s, "cli", "1.1.0", &["arko"]).unwrap();
    assert_eq!(taken.refused["arko"].cause, Cause::Taken);
    assert!(run_from_path(&s, "arko").contains("someone else's arko in the bin folder"));
    std::fs::remove_file(bin_entry(&s, "arko")).unwrap();
    let other_system = s.root.join("other-system");
    crate::test_folders::create_dir_all(&other_system).unwrap();
    let hidden = other_system.join("arko");
    write_script(&hidden, "someone else's arko");
    let mut places = s.places.clone();
    places.shadowable = vec![system, other_system];
    let s = Scratch { places, ..s };
    counted();
    let refused = install_version(&s, "cli", "1.2.0", &["arko"]).unwrap();
    assert_eq!(refused.refused["arko"].cause, Cause::Shadowed);
    assert_eq!(
        refused.refused["arko"].reason,
        format!(
            "arko would hide {}, so it isn't put on PATH",
            hidden.display()
        )
    );
    assert!(!in_bin(&s));
    assert_eq!(counted(), 0);
}
