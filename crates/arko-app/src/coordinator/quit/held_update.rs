use super::AppCoordinator;

impl AppCoordinator {
    pub(crate) fn drop_held_update_off_channel(&self, channel: arko_ui::host::UpdateChannel) {
        self.drop_held_update_if(
            |_, held| held.channel() != channel,
            "the update channel changed",
        );
    }

    pub(crate) fn show_update_notice(&self, message: String) -> bool {
        const NOTICE_MS_PER_CHARACTER: i64 = 60;
        const SHORTEST_NOTICE_MS: i64 = 10_000;
        let state = self.store().snapshot();
        let Some(window) = crate::approval_notices::notice_window(&state) else {
            return false;
        };
        let now = arko_state::store::now_ms();
        let reading_time = message.chars().count() as i64 * NOTICE_MS_PER_CHARACTER;
        self.dispatch_quietly(arko_state::Action::PushToast {
            window,
            toast: arko_state::windows::Toast {
                id: arko_ui::popovers::toast::next_toast_id(),
                kind: arko_state::windows::ToastKind::Error,
                message,
                action: None,
                icon: None,
                created_at: now,
                expires_at: Some(now + reading_time.max(SHORTEST_NOTICE_MS)),
            },
        });
        true
    }
}
