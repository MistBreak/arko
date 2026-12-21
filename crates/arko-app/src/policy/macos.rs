#[path = "../policy.rs"]
mod shared;
pub use shared::*;

use arko_engine::KeyChord;

pub fn reserved_chords(bar: &arko_engine::macos::menu::MenuBar) -> Vec<KeyChord> {
    bar.commands()
        .into_iter()
        .filter(|item| RESERVED_COMMANDS.contains(&item.command.as_str()))
        .filter_map(|item| {
            let shortcut = item.shortcut.as_ref()?;
            Some(KeyChord::new(
                shortcut.key.clone(),
                arko_engine::Modifiers(shortcut.modifiers),
            ))
        })
        .chain(std::iter::once(mac_safe_mode_chord()))
        .collect()
}
