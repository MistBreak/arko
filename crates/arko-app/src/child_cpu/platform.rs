pub use crate::platform::child_cpu_stub::{gpu_processes, sample, sample_with_footprint};

pub fn process_tree_footprint_bytes() -> Option<u64> {
    None
}

pub fn terminate_network_service(_: Option<i32>) -> bool {
    false
}
