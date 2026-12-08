use std::fs;
use std::path::Path;

#[test]
fn the_committed_header_is_current_and_has_no_comments() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let config = cbindgen::Config::from_file(root.join("../../cbindgen.toml")).unwrap();
    let mut generated = Vec::new();
    cbindgen::Builder::new()
        .with_config(config)
        .with_src(root.join("src/lib.rs"))
        .generate()
        .unwrap()
        .write(&mut generated);
    let generated: String = String::from_utf8(generated)
        .unwrap()
        .lines()
        .map(|line| match line.find("//") {
            Some(at) => line[..at].trim_end().to_owned() + "\n",
            None => line.to_owned() + "\n",
        })
        .collect();
    let path = root.join("../../include/arko_update.h");
    if std::env::var_os("ARKO_WRITE_HEADER").is_some() {
        fs::write(&path, &generated).unwrap();
    }
    let committed = fs::read_to_string(&path).unwrap().replace("\r\n", "\n");
    assert_eq!(
        committed, generated,
        "include/arko_update.h is stale: run ARKO_WRITE_HEADER=1 cargo test -p arko-update-ffi --test header"
    );
    assert!(
        !generated.contains("//") && !generated.contains("/*"),
        "the header must not carry comments"
    );
    for name in [
        "arko_update_verify_linux",
        "arko_update_verify_windows",
        "arko_update_compare_versions",
        "arko_update_check_offer",
        "ARKO_UPDATE_STATUS_NOT_NEWER",
        "ARKO_UPDATE_KIND_APPIMAGE",
        "ARKO_UPDATE_WINDOWS_CPU_ARM64",
        "arko_update_package",
        "arko_update_windows_package",
    ] {
        assert!(generated.contains(name), "{name}");
    }
    let core = fs::read_to_string(root.join("../../include/arko_core.h")).unwrap();
    for line in generated.lines().filter(|line| line.contains("arko_")) {
        for word in line.split(|c: char| !(c.is_ascii_alphanumeric() || c == '_')) {
            if word.starts_with("arko_") || word.starts_with("ARKO_") {
                assert!(
                    word.starts_with("arko_update") || word.starts_with("ARKO_UPDATE"),
                    "{word} could clash with arko_core.h"
                );
                assert!(!core.contains(word), "{word} is also in arko_core.h");
            }
        }
    }
}
