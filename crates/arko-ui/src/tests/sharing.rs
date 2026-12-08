pub(crate) struct Sharing {
    pub(crate) on: Option<arko_telemetry::consent::Consent>,
    _dir: std::path::PathBuf,
    _scope: arko_telemetry::scope::Entered,
}

pub(crate) fn on(tag: &str) -> Sharing {
    let scope = arko_telemetry::scope::isolated();
    let dir = std::env::temp_dir().join(format!("arko-ui-{tag}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("dir");
    std::fs::write(
        dir.join("telemetry.json"),
        serde_json::json!({"version": 2, "sharing": true, "installId": "11111111-2222-4333-8444-55555555555a", "decidedAt": 1, "askDoneAt": 1, "epoch": tag}).to_string(),
    )
    .expect("doc");
    let _ = arko_telemetry::client::start(arko_telemetry::Config {
        data_dir: dir.clone(),
        info: arko_telemetry::AppInfo {
            isolated: true,
            ..arko_telemetry::AppInfo::default()
        },
        url: None,
        poster: None,
        continuing: true,
        launch_props: serde_json::Map::new(),
    });
    let on = arko_telemetry::consent_now();
    assert!(on.is_some(), "sharing is on for this test");
    Sharing {
        on,
        _dir: dir,
        _scope: scope,
    }
}

impl Sharing {
    pub(crate) fn taken(&self, field: &str) -> u64 {
        arko_telemetry::counts::take(self.on.as_ref())
            .get(field)
            .and_then(serde_json::Value::as_u64)
            .unwrap_or(0)
    }
}
