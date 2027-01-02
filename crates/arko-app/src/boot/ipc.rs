use std::sync::Arc;

use crate::cli::LaunchConfig;
use crate::coordinator::AppCoordinator;

pub(super) fn start_ipc(config: &LaunchConfig, coordinator: &Arc<AppCoordinator>) {
    coordinator.scrub_stale_control_file_mirror(config.chromium_data_dir());
    let socket = config.startup.ipc.then(|| config.socket_path());
    coordinator.configure_control_socket(config.data_dir.clone(), socket);
}
