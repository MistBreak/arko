use std::os::unix::fs::symlink;

use super::fixtures::{executable, installed_stub, packaged_stub, runtime};
use super::*;

fn scratch() -> (tempfile::TempDir, PathBuf) {
    let dir = tempfile::tempdir().unwrap();
    let root = std::fs::canonicalize(dir.path()).unwrap();
    (dir, root)
}

#[test]
fn the_packages_link_to_the_launch_script_counts() {
    let (_dir, root) = scratch();
    let launch = runtime(&root.join("usr"));
    std::fs::create_dir_all(root.join("usr/bin")).unwrap();
    symlink("../lib/arko/arko-launch", root.join("usr/bin/arko")).unwrap();
    assert!(is_arko_launcher(&root.join("usr/bin/arko")));
    let alias = root.join("usr/bin/x-www-browser");
    symlink(&launch, &alias).unwrap();
    assert!(!is_arko_launcher(&alias));
}

#[test]
fn the_installers_stub_counts_only_when_its_prefix_holds_arko() {
    let (_dir, root) = scratch();
    let prefix = root.join("opt/arko-prefix");
    let target = runtime(&prefix);
    executable(&prefix.join("bin/arko"), &installed_stub(&prefix));
    assert_eq!(
        installed_launcher(&prefix.join("lib/arko/arko")),
        Some(target)
    );
    symlink("lib/arko/arko-launch", prefix.join("AppRun")).unwrap();
    assert!(installed_launcher(&prefix.join("lib/arko/arko")).is_none());
    let stub = root.join("usr/bin/arko");
    executable(&stub, &installed_stub(&prefix));
    assert!(is_arko_launcher(&stub));
    executable(&stub, &installed_stub(&root.join("nowhere")));
    assert!(!is_arko_launcher(&stub));
    executable(&stub, &installed_stub(Path::new("/$HOME")));
    assert!(!is_arko_launcher(&stub));
}

#[test]
fn the_tarballs_own_stub_counts_beside_its_runtime() {
    let (_dir, root) = scratch();
    runtime(&root.join("usr/local"));
    let stub = root.join("usr/local/bin/arko");
    executable(&stub, packaged_stub());
    assert!(is_arko_launcher(&stub));
    let elsewhere = root.join("usr/sbin/arko");
    executable(&elsewhere, packaged_stub());
    assert!(!is_arko_launcher(&elsewhere));
}

#[test]
fn other_programs_named_arko_never_count() {
    let (_dir, root) = scratch();
    let launch = runtime(&root.join("usr"));
    let other = root.join("usr/bin/arko");
    executable(&other, "#!/bin/sh\necho someone else\n");
    assert!(!is_arko_launcher(&other));
    executable(
        &other,
        &format!("{}\necho and more\n", installed_stub(&root.join("usr"))),
    );
    assert!(!is_arko_launcher(&other));
    std::fs::remove_file(root.join("usr/lib/arko/arko")).unwrap();
    std::fs::remove_file(&other).unwrap();
    symlink(&launch, &other).unwrap();
    assert!(
        !is_arko_launcher(&other),
        "a launch script with no browser beside it"
    );
    let renamed = root.join("lib/arko/other-launch");
    executable(&renamed, "#!/bin/sh\n");
    executable(&root.join("lib/arko/arko"), "browser");
    assert!(!is_arko_launcher(&renamed));
    assert!(!is_arko_launcher(&root.join("missing")));
}

#[test]
fn the_stubs_are_the_ones_the_installers_write() {
    let scripts = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../scripts/linux");
    let install = std::fs::read_to_string(scripts.join("install.sh")).unwrap();
    let written = format!(
        "printf '{}%s{}' \"$prefix\"",
        INSTALLED_STUB_START.replace('\n', "\\n"),
        INSTALLED_STUB_END.replace('\n', "\\n")
    );
    assert!(install.contains(&written), "install.sh writes {written}");
    let package = std::fs::read_to_string(scripts.join("package.py")).unwrap();
    let packed = format!(
        "launcher.write_text('{}')",
        PACKAGED_STUB.replace('\n', "\\n")
    );
    assert!(package.contains(&packed), "package.py writes {packed}");
    let formats = std::fs::read_to_string(scripts.join("linux_formats.py")).unwrap();
    assert!(formats.contains("(usr / 'bin/arko').symlink_to('../lib/arko/arko-launch')"));
}
