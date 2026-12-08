use std::collections::BTreeSet;
use std::fs;
use std::path::Path;

fn include(name: &str) -> String {
    fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../include").join(name))
        .unwrap()
        .replace("\r\n", "\n")
}

fn identifiers(header: &str) -> BTreeSet<String> {
    header
        .split(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
        .filter(|word| word.starts_with("arko_") || word.starts_with("ARKO_"))
        .map(str::to_owned)
        .collect()
}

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
    let path = root.join("../../include/arko_import.h");
    if std::env::var_os("ARKO_WRITE_HEADER").is_some() {
        fs::write(&path, &generated).unwrap();
    }
    assert_eq!(
        include("arko_import.h"),
        generated,
        "include/arko_import.h is stale: run ARKO_WRITE_HEADER=1 cargo test -p arko-import-ffi --test header"
    );
    assert!(
        !generated.contains("//") && !generated.contains("/*"),
        "the header must not carry comments"
    );
    for name in [
        "arko_import_chromium_bookmarks",
        "arko_import_netscape_bookmarks",
        "arko_import_buf_free",
        "arko_import_abi_version",
        "ARKO_IMPORT_STATUS_OK",
        "ARKO_IMPORT_MAX_INPUT_BYTES",
    ] {
        assert!(generated.contains(name), "{name}");
    }
}

#[test]
fn every_import_name_is_prefixed_and_none_clashes_with_the_other_headers() {
    let import = identifiers(&include("arko_import.h"));
    let unprefixed: Vec<_> = import
        .iter()
        .filter(|name| !name.starts_with("arko_import_") && !name.starts_with("ARKO_IMPORT_"))
        .collect();
    assert!(unprefixed.is_empty(), "{unprefixed:?}");
    for other in ["arko_core.h", "arko_update.h"] {
        let names = identifiers(&include(other));
        let shared: Vec<_> = import.intersection(&names).collect();
        assert!(shared.is_empty(), "arko_import.h and {other} both define {shared:?}");
    }
}

#[test]
fn the_header_cap_is_the_parser_cap() {
    assert_eq!(
        arko_import::ARKO_IMPORT_MAX_INPUT_BYTES,
        arko_import_core::MAX_INPUT_BYTES
    );
}
