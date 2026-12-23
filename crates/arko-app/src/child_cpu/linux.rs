use std::collections::HashMap;

use crate::platform::child_counters::collect_descendants;
pub use crate::platform::child_cpu_stub::{gpu_processes, sample, sample_with_footprint};
use crate::system_state::kib_bytes;

const MAX_CHILDREN: usize = 1024;
const MAX_DEPTH: u8 = 4;

pub(super) fn parent_and_start(stat: &str) -> Option<(u32, u64)> {
    let ppid = stat
        .get(stat.rfind(')')? + 1..)?
        .split_whitespace()
        .nth(1)?
        .parse()
        .ok()?;
    Some((ppid, crate::control_peer::start_time_in_stat(stat)?))
}

pub(super) fn private_bytes_in_smaps_rollup(text: &str) -> Option<u64> {
    kib_bytes(text, "Private_Clean")?.checked_add(kib_bytes(text, "Private_Dirty")?)
}

fn stat_of(pid: u32) -> Option<(u32, u64)> {
    parent_and_start(&crate::posix::read_lossy(format!("/proc/{pid}/stat"))?)
}

fn private_bytes(pid: u32) -> Option<u64> {
    crate::posix::read_lossy(format!("/proc/{pid}/smaps_rollup"))
        .and_then(|text| private_bytes_in_smaps_rollup(&text))
        .or_else(|| {
            kib_bytes(
                &crate::posix::read_lossy(format!("/proc/{pid}/status"))?,
                "RssAnon",
            )
        })
}

pub(super) fn tree_footprint(
    me: u32,
    own_bytes: u64,
    stats: &HashMap<u32, (u32, u64)>,
    bytes_of: impl Fn(u32) -> Option<u64>,
    stat_now: impl Fn(u32) -> Option<(u32, u64)>,
) -> u64 {
    let Some(&(_, me_started)) = stats.get(&me) else {
        return own_bytes;
    };
    let edges: Vec<(u32, u32)> = stats.iter().map(|(&pid, &(ppid, _))| (pid, ppid)).collect();
    let mut verified = HashMap::from([(me, me_started)]);
    let mut total = own_bytes;
    for (pid, ppid) in collect_descendants(me, &edges, MAX_DEPTH, MAX_CHILDREN) {
        let (Some(&parent_started), Some(&(_, started))) = (verified.get(&ppid), stats.get(&pid))
        else {
            continue;
        };
        if started < parent_started {
            continue;
        }
        let Some(bytes) = bytes_of(pid) else {
            continue;
        };
        if stat_now(pid) != Some((ppid, started)) {
            continue;
        }
        total = total.saturating_add(bytes);
        verified.insert(pid, started);
    }
    total
}

pub fn process_tree_footprint_bytes() -> Option<u64> {
    let me = std::process::id();
    let own_bytes = private_bytes(me)?;
    let Ok(entries) = std::fs::read_dir("/proc") else {
        return Some(own_bytes);
    };
    let stats: HashMap<u32, (u32, u64)> = entries
        .flatten()
        .filter_map(|entry| entry.file_name().to_str()?.parse::<u32>().ok())
        .filter_map(|pid| Some((pid, stat_of(pid)?)))
        .collect();
    Some(tree_footprint(
        me,
        own_bytes,
        &stats,
        private_bytes,
        stat_of,
    ))
}

fn cmdline_args(pid: u32) -> Option<Vec<String>> {
    let bytes = std::fs::read(format!("/proc/{pid}/cmdline")).ok()?;
    if bytes.is_empty() {
        return None;
    }
    let trimmed = bytes.strip_suffix(&[0]).unwrap_or(&bytes);
    Some(
        trimmed
            .split(|byte| *byte == 0)
            .map(|part| String::from_utf8_lossy(part).into_owned())
            .collect(),
    )
}

pub fn terminate_network_service(hint_pid: Option<i32>) -> bool {
    let me = std::process::id();
    let Some((_, me_started)) = stat_of(me) else {
        return false;
    };
    let Ok(entries) = std::fs::read_dir("/proc") else {
        return false;
    };
    let stats: HashMap<u32, (u32, u64)> = entries
        .flatten()
        .filter_map(|entry| entry.file_name().to_str()?.parse::<u32>().ok())
        .filter_map(|pid| Some((pid, stat_of(pid)?)))
        .collect();
    let edges: Vec<(u32, u32)> = stats.iter().map(|(&pid, &(ppid, _))| (pid, ppid)).collect();
    let mut verified = HashMap::from([(me, me_started)]);
    let mut descendants = Vec::new();
    for (pid, ppid) in collect_descendants(me, &edges, MAX_DEPTH, MAX_CHILDREN) {
        let (Some(&parent_started), Some(&(_, started))) = (verified.get(&ppid), stats.get(&pid))
        else {
            continue;
        };
        if started < parent_started {
            continue;
        }
        verified.insert(pid, started);
        descendants.push((pid, ppid, started));
    }
    if let Some(hint) = hint_pid
        .and_then(|pid| u32::try_from(pid).ok())
        .filter(|pid| *pid > 1)
        && let Some(pos) = descendants.iter().position(|(pid, _, _)| *pid == hint)
    {
        let favored = descendants.remove(pos);
        descendants.insert(0, favored);
    }
    for (pid, ppid, started) in descendants {
        let Ok(raw_pid) = i32::try_from(pid) else {
            continue;
        };
        let Some(argv) = cmdline_args(pid) else {
            continue;
        };
        if !crate::child_cpu::is_network_service_command(&argv) {
            continue;
        }
        if stat_of(pid) != Some((ppid, started)) {
            continue;
        }
        if unsafe { libc::kill(raw_pid, libc::SIGTERM) } == 0 {
            return true;
        }
    }
    false
}
