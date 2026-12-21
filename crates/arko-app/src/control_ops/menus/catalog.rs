use crate::control_ops::kit::refused;
use crate::coordinator::AppCoordinator;
use crate::ipc::ControlError;
use serde_json::Value;

pub(crate) fn menu_catalog(_: &AppCoordinator) -> Result<Vec<Value>, ControlError> {
    Err(refused(
        "This Arko has no menu bar the arko command can read.",
    ))
}
