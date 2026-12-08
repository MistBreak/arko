pub(crate) struct Sharing {
    dir: std::path::PathBuf,
    on: Option<arko_telemetry::consent::Consent>,
    _scope: arko_telemetry::scope::Entered,
}

pub(crate) fn sharing_on(tag: &str) -> Sharing {
    let scope = arko_telemetry::scope::isolated();
    let dir = std::env::temp_dir().join(format!("arko-ui-{tag}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("dir");
    std::fs::write(
        dir.join("telemetry.json"),
        serde_json::json!({"version": 2, "sharing": true, "installId": "11111111-2222-4333-8444-555555555562", "decidedAt": 1, "askDoneAt": 1, "epoch": tag}).to_string(),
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
        dir,
        on,
        _scope: scope,
    }
}

impl Sharing {
    pub(crate) fn taken(&self) -> serde_json::Map<String, serde_json::Value> {
        arko_telemetry::counts::take(self.on.as_ref())
    }

    pub(crate) fn timings_taken(&self) -> serde_json::Map<String, serde_json::Value> {
        arko_telemetry::perf::take(self.on.as_ref())
    }

    pub(crate) fn count_of(
        fields: &serde_json::Map<String, serde_json::Value>,
        field: &str,
    ) -> u64 {
        fields
            .get(field)
            .and_then(serde_json::Value::as_u64)
            .unwrap_or(0)
    }

    pub(crate) fn take_one(&self, field: &str) -> u64 {
        Self::count_of(&self.taken(), field)
    }
}

impl Drop for Sharing {
    fn drop(&mut self) {
        arko_telemetry::client::stop();
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}
