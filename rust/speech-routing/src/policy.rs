pub fn allows_download(
    connected: bool,
    wifi: bool,
    auto_download: bool,
    replacing_installed: bool,
    explicit: bool,
) -> bool {
    connected && (explicit || if replacing_installed { wifi && auto_download } else { auto_download })
}

pub fn should_refresh(
    since_attempt: Option<f64>,
    in_process: Option<f64>,
    cached_age: f64,
    available: bool,
    app_updated: bool,
    requested: bool,
) -> bool {
    let since = since_attempt.unwrap_or(f64::INFINITY);
    if since < 60.0 || since.is_nan() {
        return false;
    }
    if requested {
        return true;
    }
    let interval = if available { 86_400.0 } else { 3_600.0 };
    match in_process {
        Some(elapsed) => elapsed >= interval,
        None => app_updated || cached_age >= interval,
    }
}
