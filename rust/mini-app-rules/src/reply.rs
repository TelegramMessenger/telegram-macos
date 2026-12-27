use crate::json::{self, Json};
use crate::number::inset;
use crate::text::json_string;
use telegram_characters::{canonical, is_same};

#[derive(Debug, PartialEq, Eq)]
pub struct Event {
    pub name: String,
    pub data: String,
}

fn event(name: &str, data: impl Into<String>) -> Event {
    Event { name: name.to_owned(), data: data.into() }
}

fn status(name: &str, status: &str) -> Event {
    event(name, format!("{{\"status\":{}}}", json_string(status)))
}

fn error(name: &str, error: &str) -> Event {
    event(name, format!("{{\"error\":{}}}", json_string(error)))
}

fn request(name: &str, request_id: &str) -> Event {
    event(name, format!("{{\"req_id\":{}}}", json_string(request_id)))
}

pub fn theme_changed(params: &[(&str, &str)]) -> Event {
    let mut sorted = params.to_vec();
    sorted.sort_by_cached_key(|pair| canonical(pair.0));
    let mut pairs: Vec<(&str, &str)> = Vec::with_capacity(sorted.len());
    for (key, value) in sorted {
        match pairs.last_mut() {
            Some(pair) if is_same(pair.0, key) => pair.1 = value,
            _ => pairs.push((key, value)),
        }
    }
    let inner: Vec<_> =
        pairs.iter().map(|(key, value)| format!("{}:{}", json_string(key), json_string(value))).collect();
    event("theme_changed", format!("{{\"theme_params\":{{{}}}}}", inner.join(",")))
}

fn insets(name: &str, top: f64, bottom: f64, left: f64, right: f64) -> Event {
    let (bottom, left, right, top) = (inset(bottom), inset(left), inset(right), inset(top));
    event(name, format!("{{\"bottom\":{bottom},\"left\":{left},\"right\":{right},\"top\":{top}}}"))
}

pub fn safe_area_changed(top: f64, bottom: f64, left: f64, right: f64) -> Event {
    insets("safe_area_changed", top, bottom, left, right)
}

pub fn content_safe_area_changed(top: f64, bottom: f64, left: f64, right: f64) -> Event {
    insets("content_safe_area_changed", top, bottom, left, right)
}

pub fn fullscreen_changed(fullscreen: bool) -> Event {
    event("fullscreen_changed", format!("{{\"is_fullscreen\":{fullscreen}}}"))
}

pub fn popup_closed(button_id: Option<&str>) -> Event {
    let data = button_id.map(|id| format!("{{\"button_id\":{}}}", json_string(id)));
    event("popup_closed", data.unwrap_or_else(|| "{}".to_owned()))
}

pub fn biometry_info(
    available: bool,
    kind: &str,
    access_requested: bool,
    access_granted: bool,
    token_saved: bool,
    device_id: Option<&str>,
) -> Event {
    let device_id = json_string(device_id.unwrap_or(""));
    let kind = json_string(kind);
    let data = format!(
        "{{\"access_granted\":{access_granted},\"access_requested\":{access_requested},\
         \"available\":{available},\"device_id\":{device_id},\"token_saved\":{token_saved},\"type\":{kind}}}"
    );
    event("biometry_info_received", data)
}

pub fn biometry_token_updated(value: &str) -> Event {
    status("biometry_token_updated", value)
}

pub fn biometry_auth_requested(value: &str, token: Option<&str>) -> Event {
    match token {
        Some(token) => {
            let data = format!("{{\"status\":{},\"token\":{}}}", json_string(value), json_string(token));
            event("biometry_auth_requested", data)
        }
        None => status("biometry_auth_requested", value),
    }
}

pub fn file_download_requested(value: &str) -> Event {
    status("file_download_requested", value)
}

pub fn write_access_requested(allowed: bool) -> Event {
    status("write_access_requested", if allowed { "allowed" } else { "cancelled" })
}

pub fn phone_requested(sent: bool) -> Event {
    status("phone_requested", if sent { "sent" } else { "cancelled" })
}

pub fn clipboard_text_received(request_id: &str, text: Option<&str>) -> Event {
    let id = json_string(request_id);
    let data = match text {
        Some(text) => format!("{{\"data\":{},\"req_id\":{id}}}", json_string(text)),
        None => format!("{{\"req_id\":{id}}}"),
    };
    event("clipboard_text_received", data)
}

#[derive(Clone, Copy, Debug)]
pub enum StorageKind {
    Device,
    Secure,
}

impl StorageKind {
    pub fn event_name(self, suffix: &str) -> String {
        let kind = match self {
            Self::Device => "device",
            Self::Secure => "secure",
        };
        format!("{kind}_storage_{suffix}")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StorageFailure {
    Unknown,
    Quota,
    Key,
    Value,
    StorageNotEmpty,
    RestoreUnavailable,
    RestoreCancelled,
}

impl StorageFailure {
    pub fn raw(self) -> &'static str {
        match self {
            Self::Unknown => "UNKNOWN_ERROR",
            Self::Quota => "QUOTA_EXCEEDED",
            Self::Key => "KEY_INVALID",
            Self::Value => "VALUE_INVALID",
            Self::StorageNotEmpty => "STORAGE_NOT_EMPTY",
            Self::RestoreUnavailable => "RESTORE_UNAVAILABLE",
            Self::RestoreCancelled => "RESTORE_CANCELLED",
        }
    }
}

pub fn storage_key_saved(kind: StorageKind, request_id: &str) -> Event {
    request(&kind.event_name("key_saved"), request_id)
}

pub fn storage_key_received(kind: StorageKind, request_id: &str, value: Option<&str>, can_restore: bool) -> Event {
    let value = value.map_or_else(|| "null".to_owned(), json_string);
    let prefix = if can_restore { "\"can_restore\":true," } else { "" };
    let id = json_string(request_id);
    event(&kind.event_name("key_received"), format!("{{{prefix}\"req_id\":{id},\"value\":{value}}}"))
}

pub fn storage_key_restored(request_id: &str, value: Option<&str>) -> Event {
    let value = value.map_or_else(|| "null".to_owned(), json_string);
    let id = json_string(request_id);
    event("secure_storage_key_restored", format!("{{\"req_id\":{id},\"value\":{value}}}"))
}

pub fn storage_cleared(kind: StorageKind, request_id: &str) -> Event {
    request(&kind.event_name("cleared"), request_id)
}

pub fn storage_failed(kind: StorageKind, request_id: &str, failure: StorageFailure) -> Event {
    let data = format!("{{\"error\":{},\"req_id\":{}}}", json_string(failure.raw()), json_string(request_id));
    event(&kind.event_name("failed"), data)
}

pub fn custom_method_failed(request_id: &str, reason: &str) -> Event {
    let data = format!("{{\"error\":{},\"req_id\":{}}}", json_string(reason), json_string(request_id));
    event("custom_method_invoked", data)
}

pub fn invoice_closed(slug: &str, value: &str) -> Event {
    let data = format!("{{\"slug\":{},\"status\":{}}}", json_string(slug), json_string(value));
    event("invoice_closed", data)
}

pub fn requested_chat(request_id: &str, sent: bool) -> Event {
    request(if sent { "requested_chat_sent" } else { "requested_chat_failed" }, request_id)
}

pub fn prepared_message_failed(reason: &str) -> Event {
    error("prepared_message_failed", reason)
}

pub fn emoji_status_failed(reason: &str) -> Event {
    error("emoji_status_failed", reason)
}

pub fn emoji_status_access_requested(value: &str) -> Event {
    status("emoji_status_access_requested", value)
}

pub fn encode_object(object: &Json) -> String {
    if !matches!(object, Json::Object(_)) || !object.is_writable() {
        return "{}".to_owned();
    }
    let written = object.written();
    if !written.contains('\u{2028}') && !written.contains('\u{2029}') {
        return written;
    }
    written.replace('\u{2028}', "\\u2028").replace('\u{2029}', "\\u2029")
}

pub fn custom_method_invoked(request_id: &str, result_json: &str) -> Event {
    let result = json::parse(result_json.as_bytes()).unwrap_or_else(|| Json::Object(Vec::new()));
    let pairs = vec![("req_id".to_owned(), Json::String(request_id.to_owned())), ("result".to_owned(), result)];
    event("custom_method_invoked", encode_object(&Json::Object(pairs)))
}
