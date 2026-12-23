use super::*;

#[test]
fn quic_is_disabled_only_when_asked_and_otherwise_left_to_the_engine() {
    let installed = LaunchOptions::new("/Users/x/Library/Application Support/Arko/Chromium");
    assert!(!installed.disable_quic);
    let args = installed.to_args();
    assert!(
        !args.iter().any(|arg| arg == DISABLE_QUIC_SWITCH),
        "{args:?}"
    );
    let mut off = installed;
    off.disable_quic = true;
    let args = off.to_args();
    assert_eq!(
        args.iter()
            .filter(|arg| arg.as_str() == DISABLE_QUIC_SWITCH)
            .count(),
        1,
        "{args:?}"
    );
}

#[test]
fn an_explicit_quic_switch_wins_over_the_setting() {
    let mut options = LaunchOptions::new("/tmp/x");
    options.disable_quic = true;
    options.extra_switches = strings(&[ENABLE_QUIC_SWITCH]);
    let args = options.to_args();
    assert!(
        !args.iter().any(|arg| arg == DISABLE_QUIC_SWITCH),
        "{args:?}"
    );
    assert!(args.iter().any(|arg| arg == ENABLE_QUIC_SWITCH), "{args:?}");

    let mut duplicate = LaunchOptions::new("/tmp/x");
    duplicate.disable_quic = true;
    duplicate.extra_switches = strings(&[DISABLE_QUIC_SWITCH]);
    let args = duplicate.to_args();
    assert_eq!(
        args.iter()
            .filter(|arg| arg.as_str() == DISABLE_QUIC_SWITCH)
            .count(),
        1,
        "{args:?}"
    );
}
