use crate::json::Json;
use crate::reply::Event;
use crate::text::{contains, lowercased, script_string, starts_with};
use crate::url;
use telegram_characters::is_same;

pub const EVENT_PROXY_SOURCE: &str = concat!(
    "var TelegramWebviewProxyProto = function() {}; ",
    "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { ",
    "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); ",
    "}; ",
    "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"
);

pub const LOGIN_PROXY_SOURCE: &str = r#"var TelegramWebviewProxyProto = function() {};
TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) {
    if (eventName !== "oauth_request") return;
    var url = null;
    if (typeof eventData === "string" && eventData.length <= 65536) {
        try {
            var data = JSON.parse(eventData);
            if (data && typeof data.url === "string") url = data.url;
        } catch (_) {}
    }
    window.webkit.messageHandlers.performAction.postMessage({eventName: eventName, url: url});
};
var TelegramWebviewProxy = new TelegramWebviewProxyProto();"#;

const SENSITIVE_PREFIXES: [&str; 6] = [
    "web_app_biometry_",
    "web_app_secure_storage_",
    "web_app_device_storage_",
    "biometry_",
    "secure_storage_",
    "device_storage_",
];

const SENSITIVE_EVENTS: [&str; 33] = [
    "web_app_read_text_from_clipboard",
    "clipboard_text_received",
    "web_app_request_phone",
    "phone_requested",
    "web_app_invoke_custom_method",
    "custom_method_invoked",
    "web_app_request_location",
    "location_requested",
    "web_app_check_location",
    "location_checked",
    "web_app_open_location_settings",
    "web_app_request_write_access",
    "write_access_requested",
    "web_app_data_send",
    "web_app_switch_inline_query",
    "web_app_open_tg_link",
    "web_app_open_invoice",
    "invoice_closed",
    "web_app_share_to_story",
    "web_app_set_emoji_status",
    "emoji_status_set",
    "emoji_status_failed",
    "web_app_request_emoji_status_access",
    "emoji_status_access_requested",
    "web_app_request_file_download",
    "file_download_requested",
    "web_app_send_prepared_message",
    "prepared_message_sent",
    "prepared_message_failed",
    "web_app_verify_age",
    "web_app_request_chat",
    "requested_chat_sent",
    "requested_chat_failed",
];

pub fn is_sensitive(event: &str) -> bool {
    SENSITIVE_PREFIXES.iter().any(|prefix| starts_with(event, prefix))
        || SENSITIVE_EVENTS.iter().any(|name| is_same(event, name))
}

pub fn works_while_hidden(event: &str) -> bool {
    matches!(
        event,
        "web_app_ready"
            | "web_app_expand"
            | "web_app_close"
            | "web_app_request_theme"
            | "web_app_request_viewport"
            | "web_app_request_safe_area"
            | "web_app_request_content_safe_area"
            | "web_app_setup_main_button"
            | "web_app_setup_secondary_button"
            | "web_app_setup_back_button"
            | "web_app_setup_settings_button"
            | "web_app_setup_closing_behavior"
            | "web_app_set_background_color"
            | "web_app_set_header_color"
            | "web_app_set_bottom_bar_color"
            | "web_app_invoke_custom_method"
            | "web_app_check_location"
            | "web_app_biometry_get_info"
            | "web_app_biometry_update_token"
            | "web_app_device_storage_save_key"
            | "web_app_device_storage_get_key"
            | "web_app_device_storage_clear"
            | "web_app_secure_storage_save_key"
            | "web_app_secure_storage_get_key"
            | "web_app_secure_storage_clear"
    )
}

pub fn origin(scheme: Option<&str>, host: Option<&str>, port: Option<i64>) -> Option<String> {
    let scheme = lowercased(scheme?);
    let scheme = ["https", "http"].into_iter().find(|known| is_same(&scheme, known))?;
    let mut host = lowercased(host?);
    if host.is_empty() {
        return None;
    }
    if contains(&host, ':') && !starts_with(&host, "[") {
        host = format!("[{host}]");
    }
    let usual = if scheme == "http" { 80 } else { 443 };
    Some(match port {
        Some(port) if port != usual => format!("{scheme}://{host}:{port}"),
        _ => format!("{scheme}://{host}"),
    })
}

pub fn response_script(event: &str, data: Option<&str>, same_origin: bool, origin: Option<&str>) -> Option<String> {
    let name = script_string(event);
    let data = data.unwrap_or("null");
    let script = format!("window.TelegramGameProxy.receiveEvent({name}, {data})");
    if !same_origin && !is_sensitive(event) {
        return Some(script);
    }
    let origin = script_string(origin?);
    Some(format!("if (window.location.origin === {origin}) {{ {script} }}"))
}

pub fn accepts(
    event: &str,
    same_origin: bool,
    main_frame: bool,
    trusted: &[&str],
    message_origin: Option<&str>,
    current_origin: Option<&str>,
) -> bool {
    if !main_frame {
        return false;
    }
    if !same_origin && !is_sensitive(event) {
        return true;
    }
    message_origin.is_some_and(|origin| {
        trusted.iter().any(|known| is_same(known, origin)) && current_origin.is_some_and(|now| is_same(now, origin))
    })
}

pub fn permits_response(event: &str, same_origin: bool, trusted: &[&str], current_origin: Option<&str>) -> bool {
    if !same_origin && !is_sensitive(event) {
        return true;
    }
    current_origin.is_some_and(|origin| trusted.iter().any(|known| is_same(known, origin)))
}

pub fn rejection(event: &str, payload: Option<&Json>) -> Option<Event> {
    let string = |key| payload.and_then(|payload| payload.get(key)).and_then(Json::string);
    let text = |value: &str| Json::String(value.to_owned());
    let request = string("req_id").map(|id| ("req_id", text(id)));
    let status = |value| Some(("status", text(value)));
    let error = || Some(("error", text("UNKNOWN_ERROR")));
    let unavailable = || Some(("available", Json::Bool(false)));
    let (name, pairs) = match event {
        "web_app_biometry_request_auth" => ("biometry_auth_requested", vec![status("failed")]),
        "web_app_biometry_update_token" => ("biometry_token_updated", vec![status("failed")]),
        "web_app_secure_storage_save_key"
        | "web_app_secure_storage_get_key"
        | "web_app_secure_storage_restore_key"
        | "web_app_secure_storage_clear" => ("secure_storage_failed", vec![Some(request?), error()]),
        "web_app_device_storage_save_key" | "web_app_device_storage_get_key" | "web_app_device_storage_clear" => {
            ("device_storage_failed", vec![Some(request?), error()])
        }
        "web_app_read_text_from_clipboard" => ("clipboard_text_received", vec![Some(request?)]),
        "web_app_invoke_custom_method" => ("custom_method_invoked", vec![Some(request?), error()]),
        "web_app_request_chat" => ("requested_chat_failed", vec![Some(request?)]),
        "web_app_request_phone" => ("phone_requested", vec![status("cancelled")]),
        "web_app_request_write_access" => ("write_access_requested", vec![status("cancelled")]),
        "web_app_request_location" => ("location_requested", vec![unavailable()]),
        "web_app_check_location" => ("location_checked", vec![unavailable()]),
        "web_app_open_invoice" => {
            let slug = ("slug", text(string("slug")?));
            ("invoice_closed", vec![Some(slug), status("failed")])
        }
        "web_app_set_emoji_status" => ("emoji_status_failed", vec![error()]),
        "web_app_request_emoji_status_access" => ("emoji_status_access_requested", vec![status("cancelled")]),
        "web_app_request_file_download" => ("file_download_requested", vec![status("cancelled")]),
        "web_app_send_prepared_message" => ("prepared_message_failed", vec![error()]),
        _ => return None,
    };
    let pairs = pairs.into_iter().flatten().map(|(key, value)| (key.to_owned(), value)).collect();
    Some(Event { name: name.to_owned(), data: Json::Object(pairs).written() })
}

pub fn rejection_script(
    event: &str,
    payload: Option<&Json>,
    same_origin: bool,
    main_frame: bool,
    sender_origin: Option<&str>,
) -> Option<String> {
    if same_origin || !main_frame {
        return None;
    }
    let origin = script_string(sender_origin?);
    let reply = rejection(event, payload)?;
    let name = script_string(&reply.name);
    let data = reply.data;
    Some(format!(
        "if (window.location.origin === {origin} && window.TelegramGameProxy && \
         window.TelegramGameProxy.receiveEvent) {{ window.TelegramGameProxy.receiveEvent({name}, {data}) }}"
    ))
}

pub fn origin_of(address: &str) -> Option<String> {
    let url = url::parse(address)?;
    origin(url.scheme.as_deref(), url.host.as_deref(), url.port)
}

#[derive(Clone, Copy)]
pub struct Site<'a> {
    pub scheme: Option<&'a str>,
    pub host: Option<&'a str>,
    pub port: Option<i64>,
}

pub fn is_www_counterpart(launch: Site, target: Site) -> bool {
    let scheme = |site: Site| site.scheme.map(lowercased);
    let host = |site: Site| site.host.map(lowercased).filter(|host| !host.is_empty());
    let Some(first) = scheme(launch).filter(|scheme| scheme == "https" || scheme == "http") else {
        return false;
    };
    if scheme(target).is_none_or(|scheme| scheme != "https") {
        return false;
    }
    let (Some(from), Some(to)) = (host(launch), host(target)) else {
        return false;
    };
    if !is_same(&to, &format!("www.{from}")) && !is_same(&from, &format!("www.{to}")) {
        return false;
    }
    let usual = if first == "https" { 443 } else { 80 };
    target.port.unwrap_or(443) == launch.port.unwrap_or(usual)
}
