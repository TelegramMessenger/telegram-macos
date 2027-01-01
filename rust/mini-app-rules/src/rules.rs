use crate::download_name;
use crate::json::{self, Json};
use crate::media;
use crate::number::{Number, exact};
use crate::reply::StorageFailure;
use crate::text::{
    clusters, ends_with, has_control, has_space_or_newline, lowercased, starts_with, trimmed, without_spaces,
};
use crate::url::{self, parse_or_encoded};
use telegram_characters::is_same;

const MAX_SEND_DATA_BYTES: usize = 4096;
const MAX_BIOMETRY_TOKEN_BYTES: usize = 1024;
const MAX_POPUP_TITLE_LENGTH: usize = 64;
const MAX_POPUP_MESSAGE_LENGTH: usize = 256;
const MAX_POPUP_BUTTON_TEXT_LENGTH: usize = 64;
const MAX_POPUP_BUTTON_ID_LENGTH: usize = 64;
const MAX_POPUP_BUTTONS: usize = 3;
const GESTURE_WINDOW_SECONDS: f64 = 10.0;

const BLOCKED_OPEN_LINK_SCHEMES: [&str; 6] = ["javascript", "data", "file", "vbscript", "blob", "about"];
const ALLOWED_INLINE_CHAT_TYPES: [&str; 4] = ["users", "bots", "groups", "channels"];
const PHOTO_EXTENSIONS: [&str; 19] = [
    ".jpg", ".jpeg", ".jpe", ".jfif", ".png", ".gif", ".tiff", ".tif", ".webp", ".heic", ".heif", ".avif", ".bmp",
    ".jxl", ".apng", ".jif", ".jfi", ".pjpeg", ".pjp",
];
const VIDEO_EXTENSIONS: [&str; 11] =
    [".mp4", ".mov", ".m4v", ".webm", ".mkv", ".3gp", ".3g2", ".qt", ".mpg", ".mpeg", ".avi"];

fn longer_than(value: &str, limit: usize) -> bool {
    clusters(value).nth(limit).is_some()
}

fn text<'a>(payload: &'a Json, key: &str) -> Option<&'a str> {
    payload.get(key).and_then(Json::string)
}

fn exact_int64(value: &Json) -> Option<i64> {
    value.number().map(Number::double).filter(|value| value.is_finite()).and_then(exact)
}

pub fn is_verify_age_bot(bot_username: Option<&str>, configured_username: &str) -> bool {
    let bot = trimmed(bot_username.unwrap_or(""));
    let configured = trimmed(configured_username);
    !bot.is_empty() && !configured.is_empty() && is_same(&lowercased(bot), &lowercased(configured))
}

pub fn verify_age(payload: Option<&Json>, minimum_age: i32, is_bot: bool) -> Option<bool> {
    if !is_bot {
        return None;
    }
    let payload = payload?;
    let passed = payload.get("passed")?.boolean()?;
    let age = payload.get("age")?.number()?.double();
    age.is_finite().then(|| passed && age >= f64::from(minimum_age))
}

pub fn sanitize_download_file_name(raw: &str) -> Option<String> {
    let name = trimmed(raw);
    let refused = name.is_empty()
        || is_same(name, ".")
        || is_same(name, "..")
        || name.contains('/')
        || name.contains('\\')
        || has_control(name);
    if refused {
        return None;
    }
    download_name::file_name(name, cfg!(target_os = "windows"))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DownloadKind {
    Photo,
    Video,
    File,
}

pub fn download_kind(file_name: &str) -> DownloadKind {
    let lower = lowercased(file_name);
    if PHOTO_EXTENSIONS.iter().any(|ending| ends_with(&lower, ending)) {
        return DownloadKind::Photo;
    }
    if VIDEO_EXTENSIONS.iter().any(|ending| ends_with(&lower, ending)) {
        return DownloadKind::Video;
    }
    DownloadKind::File
}

#[derive(Debug, PartialEq, Eq)]
pub struct SwitchInline {
    pub input_text: String,
    pub chat_types: Vec<String>,
}

pub fn switch_inline_query(payload: Option<&Json>, bot_username: Option<&str>) -> Option<SwitchInline> {
    let payload = payload?;
    let query = text(payload, "query")?;
    let username = trimmed(bot_username?);
    if username.is_empty() {
        return None;
    }
    let mut chat_types: Vec<String> = Vec::new();
    if let Some(raw) = payload.get("chat_types") {
        let Json::Array(entries) = raw else { return None };
        let entries: Vec<&str> = entries.iter().map(Json::string).collect::<Option<_>>()?;
        for entry in &entries {
            let allowed = ALLOWED_INLINE_CHAT_TYPES.iter().any(|kind| is_same(entry, kind));
            if allowed && !chat_types.iter().any(|seen| is_same(seen, entry)) {
                chat_types.push((*entry).to_owned());
            }
        }
        if !entries.is_empty() && chat_types.is_empty() {
            return None;
        }
    }
    Some(SwitchInline { input_text: format!("@{username} {query}"), chat_types })
}

pub fn send_data_payload(payload: Option<&Json>, is_simple: bool) -> Option<String> {
    if !is_simple {
        return None;
    }
    let encoded = match payload?.get("data")? {
        Json::String(value) => value.clone(),
        value if value.is_container() => value.written(),
        _ => return None,
    };
    (!encoded.is_empty() && encoded.len() <= MAX_SEND_DATA_BYTES).then_some(encoded)
}

pub fn send_data(raw_data: Option<&str>, is_simple: bool) -> Option<String> {
    if !is_simple {
        return None;
    }
    let payload = json::object(raw_data?.as_bytes())?;
    send_data_payload(Some(&payload), true)
}

#[derive(Debug, PartialEq, Eq)]
pub struct CustomMethod {
    pub request_id: String,
    pub method: String,
    pub params: String,
}

pub fn custom_method(payload: Option<&Json>) -> Option<CustomMethod> {
    let payload = payload?;
    let request_id = text(payload, "req_id")?.to_owned();
    let method = text(payload, "method").filter(|method| !method.is_empty())?.to_owned();
    let params = match payload.get("params")? {
        Json::String(value) => value.clone(),
        value => value.written(),
    };
    Some(CustomMethod { request_id, method, params })
}

pub fn is_whitelisted_bot(raw_bot_id: Option<i64>, configured_values: Option<&[Json]>) -> bool {
    let (Some(id), Some(values)) = (raw_bot_id, configured_values) else {
        return false;
    };
    values.iter().any(|value| exact_int64(value) == Some(id))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ButtonKind {
    Default,
    Destructive,
    Ok,
    Close,
    Cancel,
}

impl ButtonKind {
    const ALL: [Self; 5] = [Self::Default, Self::Destructive, Self::Ok, Self::Close, Self::Cancel];

    pub fn raw(self) -> &'static str {
        match self {
            Self::Default => "default",
            Self::Destructive => "destructive",
            Self::Ok => "ok",
            Self::Close => "close",
            Self::Cancel => "cancel",
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct PopupButton {
    pub id: String,
    pub kind: ButtonKind,
    pub title: Option<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Popup {
    pub title: String,
    pub message: String,
    pub buttons: Vec<PopupButton>,
}

fn optional<'a>(entry: &'a Json, key: &str) -> Option<&'a Json> {
    entry.get(key).filter(|value| !matches!(value, Json::Null))
}

fn popup_button(entry: &Json) -> Option<PopupButton> {
    let id = match optional(entry, "id") {
        Some(raw) => raw.string().filter(|id| !longer_than(id, MAX_POPUP_BUTTON_ID_LENGTH))?,
        None => "",
    };
    let name = match optional(entry, "type") {
        Some(raw) => raw.string()?,
        None => "default",
    };
    let kind = ButtonKind::ALL.into_iter().find(|kind| is_same(kind.raw(), name))?;
    let title = match kind {
        ButtonKind::Default | ButtonKind::Destructive => {
            let title = trimmed(text(entry, "text")?);
            if title.is_empty() || longer_than(title, MAX_POPUP_BUTTON_TEXT_LENGTH) {
                return None;
            }
            Some(title.to_owned())
        }
        _ => None,
    };
    Some(PopupButton { id: id.to_owned(), kind, title })
}

pub fn popup(payload: Option<&Json>, default_title: &str) -> Option<Popup> {
    let payload = payload?;
    let message = trimmed(text(payload, "message")?);
    if message.is_empty() || longer_than(message, MAX_POPUP_MESSAGE_LENGTH) {
        return None;
    }
    let mut title = default_title;
    if let Some(raw) = optional(payload, "title") {
        let given = trimmed(raw.string()?);
        if longer_than(given, MAX_POPUP_TITLE_LENGTH) {
            return None;
        }
        if !given.is_empty() {
            title = given;
        }
    }
    let buttons = match payload.get("buttons") {
        None => vec![PopupButton { id: String::new(), kind: ButtonKind::Close, title: None }],
        Some(Json::Array(list)) if list.iter().all(|entry| matches!(entry, Json::Object(_))) => {
            list.iter().filter_map(popup_button).take(MAX_POPUP_BUTTONS).collect()
        }
        Some(_) => return None,
    };
    if buttons.is_empty() {
        return None;
    }
    Some(Popup { title: title.to_owned(), message: message.to_owned(), buttons })
}

#[derive(Debug, PartialEq, Eq)]
pub enum BiometryToken<'a> {
    Invalid,
    Update(&'a str),
}

pub fn biometry_token_update(payload: Option<&Json>) -> Option<BiometryToken<'_>> {
    let token = text(payload?, "token")?;
    Some(if token.len() > MAX_BIOMETRY_TOKEN_BYTES { BiometryToken::Invalid } else { BiometryToken::Update(token) })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StorageOperation {
    Save,
    Get,
    Clear,
    Restore,
}

#[derive(Debug, PartialEq, Eq)]
pub enum StorageDecision<'a> {
    Fail { request_id: &'a str, error: StorageFailure },
    Save { request_id: &'a str, key: &'a str, value: Option<&'a str> },
    Get { request_id: &'a str, key: &'a str },
    Clear { request_id: &'a str },
    Restore { request_id: &'a str, key: &'a str },
}

pub fn storage_request(
    operation: StorageOperation,
    payload: Option<&Json>,
    has_bot: bool,
) -> Option<StorageDecision<'_>> {
    let payload = payload?;
    let request_id = text(payload, "req_id")?;
    let fail = |error| Some(StorageDecision::Fail { request_id, error });
    if !has_bot {
        return fail(StorageFailure::Unknown);
    }
    if operation == StorageOperation::Clear {
        return Some(StorageDecision::Clear { request_id });
    }
    let Some(key) = text(payload, "key") else {
        return fail(StorageFailure::Key);
    };
    match operation {
        StorageOperation::Get => Some(StorageDecision::Get { request_id, key }),
        StorageOperation::Restore => Some(StorageDecision::Restore { request_id, key }),
        StorageOperation::Clear => Some(StorageDecision::Clear { request_id }),
        StorageOperation::Save => match payload.get("value") {
            Some(Json::String(value)) => Some(StorageDecision::Save { request_id, key, value: Some(value) }),
            Some(Json::Null) => Some(StorageDecision::Save { request_id, key, value: None }),
            _ => fail(StorageFailure::Value),
        },
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EmojiFailure {
    InvalidEmoji,
    InvalidDuration,
}

impl EmojiFailure {
    pub fn raw(self) -> &'static str {
        match self {
            Self::InvalidEmoji => "SUGGESTED_EMOJI_INVALID",
            Self::InvalidDuration => "DURATION_INVALID",
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct EmojiStatus {
    pub file_id: i64,
    pub duration: Option<i32>,
}

pub fn parse_emoji_status(data: Option<&Json>, timestamp: i32) -> Result<EmojiStatus, EmojiFailure> {
    let file_id = data
        .and_then(|data| text(data, "custom_emoji_id"))
        .and_then(|value| value.parse::<i64>().ok())
        .filter(|&id| id != 0)
        .ok_or(EmojiFailure::InvalidEmoji)?;
    let mut duration = None;
    if let Some(value) = data.and_then(|data| optional(data, "duration")) {
        let seconds = value
            .string()
            .and_then(|value| value.parse::<i64>().ok())
            .or_else(|| exact_int64(value))
            .filter(|&value| value >= 0)
            .and_then(|value| i32::try_from(value).ok())
            .ok_or(EmojiFailure::InvalidDuration)?;
        duration = (seconds != 0).then_some(seconds);
    }
    if duration.is_some_and(|seconds| timestamp.checked_add(seconds).is_none()) {
        return Err(EmojiFailure::InvalidDuration);
    }
    Ok(EmojiStatus { file_id, duration })
}

#[derive(Clone, Copy, Debug, Default)]
pub struct UserGesture {
    pub timestamp: Option<f64>,
}

impl UserGesture {
    pub fn is_recent(&self, now: f64) -> bool {
        self.timestamp.is_some_and(|then| {
            let elapsed = now - then;
            (0.0..=GESTURE_WINDOW_SECONDS).contains(&elapsed)
        })
    }

    pub fn consume_if_recent(&mut self, now: f64) -> bool {
        let recent = self.is_recent(now);
        if recent {
            self.timestamp = None;
        }
        recent
    }
}

pub fn telegram_link(path_full: &str, me_url_prefix: &str) -> Option<String> {
    let refused = !starts_with(path_full, "/")
        || starts_with(path_full, "//")
        || path_full.contains('#')
        || path_full.contains('\\')
        || has_space_or_newline(path_full)
        || has_control(path_full);
    if refused {
        return None;
    }
    let base = match me_url_prefix.strip_suffix('/') {
        Some(base) if ends_with(me_url_prefix, "/") => base,
        _ => me_url_prefix,
    };
    let base_url = url::parse(base)?;
    let scheme = lowercased(base_url.scheme.as_deref()?);
    let host = lowercased(base_url.host.as_deref()?);
    if !(scheme == "https" || scheme == "http") || host.is_empty() {
        return None;
    }
    let link = url::parse(&format!("{base}{path_full}"))?;
    let same = link.scheme.as_deref().is_some_and(|other| lowercased(other) == scheme)
        && link.host.as_deref().is_some_and(|other| is_same(&lowercased(other), &host))
        && link.port == base_url.port;
    (same && !link.user && !link.password && !link.fragment).then_some(link.absolute)
}

#[derive(Debug, PartialEq, Eq)]
pub struct OpenLink<'a> {
    pub url: &'a str,
    pub scheme: String,
    pub try_instant_view: bool,
}

pub fn open_link(payload: Option<&Json>) -> Option<OpenLink<'_>> {
    let payload = payload?;
    let raw = text(payload, "url").filter(|raw| !has_control(raw))?;
    let url = without_spaces(raw);
    if url.is_empty() {
        return None;
    }
    let scheme = lowercased(parse_or_encoded(url)?.scheme.as_deref()?);
    if scheme.is_empty() || BLOCKED_OPEN_LINK_SCHEMES.contains(&scheme.as_str()) {
        return None;
    }
    let try_instant_view = payload.get("try_instant_view").and_then(Json::boolean).unwrap_or(false);
    Some(OpenLink { url, scheme, try_instant_view })
}

#[derive(Debug, PartialEq, Eq)]
pub enum Download<'a> {
    Reject,
    File { url: &'a str, file_name: String, kind: DownloadKind },
}

pub fn download_request(payload: Option<&Json>) -> Option<Download<'_>> {
    let payload = payload?;
    let url = text(payload, "url")?;
    let raw_name = text(payload, "file_name")?;
    let name = media::is_allowed(url).then(|| sanitize_download_file_name(raw_name)).flatten();
    Some(match name {
        Some(file_name) => {
            let kind = download_kind(&file_name);
            Download::File { url, file_name, kind }
        }
        None => Download::Reject,
    })
}

#[derive(Debug, PartialEq, Eq)]
pub struct ShareToStory<'a> {
    pub media_url: &'a str,
    pub text: Option<&'a str>,
}

pub fn share_to_story(payload: Option<&Json>) -> Option<ShareToStory<'_>> {
    let payload = payload?;
    let media_url = text(payload, "media_url").filter(|url| media::is_allowed(url))?;
    Some(ShareToStory { media_url, text: text(payload, "text") })
}
