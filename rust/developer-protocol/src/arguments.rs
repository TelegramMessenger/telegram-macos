use crate::{ARGUMENTS, Json};

const FILE_LIMIT: usize = 4 << 20;
const SCREEN_LIMIT: usize = 1 << 20;
const APP_ICON_LIMIT: usize = (256 << 10) / 3 * 4 + 4;

pub(crate) fn names(method: &str, list: &str) -> Vec<&'static str> {
    match ARGUMENTS.get(method).and_then(|spec| spec.get(list)) {
        Some(Json::Array(names)) => names.iter().filter_map(Json::string).collect(),
        _ => Vec::new(),
    }
}

pub fn valid_screen_id(value: &str) -> bool {
    (1..=96).contains(&value.len())
        && !value.starts_with('.')
        && !value.contains("..")
        && value.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"._-".contains(&byte))
}

fn valid_app_id(value: &str) -> bool {
    let bytes = value.as_bytes();
    (3..=48).contains(&bytes.len())
        && bytes.first().is_some_and(u8::is_ascii_lowercase)
        && bytes.last().is_some_and(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit())
        && !value.contains("..")
        && !value.contains("--")
        && bytes.iter().all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || b".-".contains(byte))
}

fn own_skin_name(value: &str) -> bool {
    valid_screen_id(value) && !value.bytes().any(|byte| byte.is_ascii_uppercase()) && !["builtin", "add"].contains(&value)
}

fn blank(value: &str) -> bool {
    value.chars().all(|character| character.is_whitespace() || character == '\u{200b}')
}

fn within(value: &str, least: i64, most: i64) -> bool {
    value.parse::<i64>().is_ok_and(|number| (least..=most).contains(&number))
}

fn accepts(method: &str, key: &str, value: &str) -> bool {
    let length = value.len();
    let bounded = |limit: usize| length <= limit && !value.contains('\0');
    match key {
        "skin" => method == "contract_test" && value == "builtin" || own_skin_name(value),
        "id" | "screen" | "component" => valid_screen_id(value),
        "screens" => value.split(',').count() <= 4 && value.split(',').all(valid_screen_id),
        "slot" => ["settings", "chatList.leading"].contains(&value),
        "brief" => (1..=1024).contains(&length) && !blank(value),
        "style" | "theme" => (2..=16384).contains(&length),
        "template" => value == "empty" || own_skin_name(value),
        "source" if method == "skin_import" => (1..=2 << 20).contains(&length),
        "files" if method == "skin_import" => (2..=2 << 20).contains(&length),
        "source" if method == "skin_override" || method == "skin_add_screen" => bounded(128 << 10),
        "text" => length <= FILE_LIMIT,
        "base64" => length <= FILE_LIMIT.div_ceil(3) * 4,
        "name" if method == "component" => (1..=96).contains(&length) && value.bytes().all(|byte| (32..=126).contains(&byte)),
        "name" | "since" => true,
        "kind" => ["plugin", "screen"].contains(&value),
        "variants" | "source" | "edits" => !value.is_empty() && bounded(SCREEN_LIMIT),
        "app" => valid_app_id(value),
        "icon" => !value.is_empty() && length <= APP_ICON_LIMIT,
        "budget" => within(value, 1, 12),
        "seconds" => within(value, 1, 60),
        "direction" => ["forward", "back"].contains(&value),
        "mode" => ["live", "mock"].contains(&value),
        "discard" | "anonymize" | "dry_run" | "fix" => value == "true" || value == "false",
        "step" | "offset" | "to" | "points" | "color" | "steps" | "version" => {
            (1..=7).contains(&length) && value.bytes().all(|byte| byte.is_ascii_digit())
        }
        "tokens" => within(value, 256, 64000),
        "width" => within(value, 1, 4096),
        "limit" => within(value, 1, 40),
        _ => !value.is_empty() && bounded(4096),
    }
}

pub(crate) fn validate(method: &str, params: &[&str]) -> bool {
    let (required, optional) = (names(method, "required"), names(method, "optional"));
    let given = |name: &str| params.chunks_exact(2).any(|pair| pair[0] == name);
    ARGUMENTS.get(method).is_some()
        && required.iter().all(|name| given(name))
        && params.chunks_exact(2).all(|pair| {
            (required.contains(&pair[0]) || optional.contains(&pair[0])) && accepts(method, pair[0], pair[1])
        })
        && match method {
            "tree" => given("project") != given("screen"),
            "check" => ["project", "screen", "app", "skin"].iter().filter(|name| given(name)).count() == 1,
            "write_file" => given("text") != given("base64"),
            "skin_set_tokens" => given("style") || given("theme"),
            "skin_create" => given("brief") || given("template"),
            "skin_import" => given("source") != given("files"),
            _ => true,
        }
}
