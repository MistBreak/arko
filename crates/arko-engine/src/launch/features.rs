use std::collections::HashSet;

pub(crate) fn feature_name(entry: &str) -> &str {
    let entry = entry.trim_matches(chromium_whitespace);
    let entry = entry
        .strip_prefix('*')
        .unwrap_or(entry)
        .trim_start_matches(chromium_whitespace);
    let end = entry.find(['<', ':', '.']).unwrap_or(entry.len());
    entry[..end].trim_end_matches(chromium_whitespace)
}

pub(crate) fn chromium_whitespace(c: char) -> bool {
    matches!(c, '\t' | '\n' | '\u{b}' | '\u{c}' | '\r' | ' ')
}

pub fn as_chromium_reads(arg: &str) -> String {
    arg.trim_matches(chromium_whitespace).to_owned()
}

fn disable_list(arg: &str) -> Option<&str> {
    let name = arg.strip_prefix("--").or_else(|| arg.strip_prefix('-'))?;
    name.strip_prefix("disable-features=")
}

pub(super) fn enable_list(arg: &str) -> Option<&str> {
    let name = arg.strip_prefix("--").or_else(|| arg.strip_prefix('-'))?;
    name.strip_prefix("enable-features=")
}

pub fn keep_feature_enabled(args: Vec<String>, feature: &str) -> Vec<String> {
    args.into_iter()
        .filter_map(|arg| {
            let Some(list) = disable_list(&arg) else {
                return Some(arg);
            };
            let kept: Vec<&str> = list
                .split(',')
                .map(|entry| entry.trim_matches(chromium_whitespace))
                .filter(|entry| {
                    !entry.is_empty() && entry.is_ascii() && feature_name(entry) != feature
                })
                .collect();
            (!kept.is_empty()).then(|| format!("--disable-features={}", kept.join(",")))
        })
        .collect()
}

pub fn well_formed_enable_entry(entry: &str) -> bool {
    let trimmed = |text: &str| text.trim_matches(chromium_whitespace).to_owned();
    let at_most_one = |text: &str, separator: char| text.matches(separator).count() <= 1;
    let head = entry.split(':').next().unwrap_or_default();
    let name_and_study = head.split('.').next().unwrap_or_default();
    entry.is_ascii()
        && at_most_one(entry, ':')
        && !trimmed(head).is_empty()
        && at_most_one(head, '.')
        && !trimmed(name_and_study).is_empty()
        && at_most_one(name_and_study, '<')
}

pub fn drop_malformed_enables(args: Vec<String>) -> Vec<String> {
    let mut terminated = false;
    args.into_iter()
        .filter_map(|arg| {
            if terminated || arg == "--" {
                terminated = true;
                return Some(arg);
            }
            let (kind, list, keep): (&str, &str, fn(&str) -> bool) =
                if let Some(list) = enable_list(&arg) {
                    ("enable", list, well_formed_enable_entry)
                } else if let Some(list) = disable_list(&arg) {
                    ("disable", list, str::is_ascii)
                } else {
                    return Some(arg);
                };
            let kept: Vec<&str> = list
                .split(',')
                .map(|entry| entry.trim_matches(chromium_whitespace))
                .filter(|entry| !entry.is_empty() && keep(entry))
                .collect();
            (!kept.is_empty()).then(|| format!("--{kind}-features={}", kept.join(",")))
        })
        .collect()
}

pub fn merge_feature_lists(args: &[String]) -> Vec<String> {
    let mut switches = Vec::new();
    let mut positional = Vec::new();
    let mut entries: Vec<(bool, &str)> = Vec::new();
    let mut terminated = false;
    for arg in args {
        if terminated || arg == "--" {
            terminated = true;
            positional.push(arg.clone());
            continue;
        }
        let (enable, list) = if let Some(list) = arg.strip_prefix("--enable-features=") {
            (true, list)
        } else if let Some(list) = arg.strip_prefix("--disable-features=") {
            (false, list)
        } else {
            switches.push(arg.clone());
            continue;
        };
        entries.extend(
            list.split(',')
                .filter(|entry| !entry.is_empty())
                .map(|entry| (enable, entry)),
        );
    }
    let mut decided = HashSet::new();
    let mut enabled = Vec::new();
    let mut disabled = Vec::new();
    for &(enable, entry) in entries.iter().rev() {
        if decided.insert(feature_name(entry)) {
            if enable {
                enabled.push(entry)
            } else {
                disabled.push(entry)
            }
        }
    }
    enabled.reverse();
    disabled.reverse();
    if !enabled.is_empty() {
        switches.push(format!("--enable-features={}", enabled.join(",")));
    }
    if !disabled.is_empty() {
        switches.push(format!("--disable-features={}", disabled.join(",")));
    }
    switches.extend(positional);
    switches
}
