use crate::arguments::names;
use crate::instructions::INSTRUCTIONS;
use crate::{ARGUMENTS, Json, object, pairs, resource, text};
use loom_mini_app_rules::json;
use std::sync::LazyLock;

const VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

static TOOLS: LazyLock<Json> = LazyLock::new(|| resource(include_str!("Tools.json")));
static FIELDS: LazyLock<Json> = LazyLock::new(|| resource(include_str!("Fields.json")));

fn list(names: &[&str]) -> Json {
    Json::Array(names.iter().map(|name| text(name)).collect())
}

fn described(kind: &str, description: &str) -> Json {
    object([("type", text(kind)), ("description", text(description))])
}

fn field(method: &str, key: &str) -> Json {
    if key == "source" && method.starts_with("skin_") {
        let description = if method == "skin_import" { "UTF-8 .tgskin JSON" } else { "Complete Loom source or an empty string to remove." };
        return described("string", description);
    }
    let name = match (method, key) {
        ("task", "variants") => "candidates",
        ("ast", "edits") => "ast",
        _ => key,
    };
    match FIELDS.get(name) {
        Some(Json::Object(pairs)) => Json::Object(pairs.iter().map(|(key, value)| (key.clone(), copy(value))).collect()),
        _ => object([("type", text("string"))]),
    }
}

fn copy(value: &Json) -> Json {
    match value {
        Json::Null => Json::Null,
        Json::Bool(value) => Json::Bool(*value),
        Json::Number(value) => Json::Number(*value),
        Json::String(value) => text(value),
        Json::Array(items) => Json::Array(items.iter().map(copy).collect()),
        Json::Object(pairs) => Json::Object(pairs.iter().map(|(key, value)| (key.clone(), copy(value))).collect()),
    }
}

fn schema(method: &str, description: &str) -> Json {
    let required = names(method, "required");
    let properties = required.iter().copied().chain(names(method, "optional")).map(|key| (key, field(method, key)));
    let mut input = vec![
        ("type", text("object")),
        ("properties", object(properties)),
        ("required", list(&required)),
        ("additionalProperties", Json::Bool(false)),
    ];
    let either = match method {
        "write_file" => Some(["text", "base64"]),
        "skin_import" => Some(["source", "files"]),
        _ => None,
    };
    if let Some(either) = either {
        input.push(("oneOf", Json::Array(either.iter().map(|name| object([("required", list(&[name]))])).collect())));
    }
    object([("name", text(&format!("loom_{method}"))), ("description", text(description)), ("inputSchema", object(input))])
}

fn tools() -> Json {
    let mut tools: Vec<_> = pairs(Some(&TOOLS)).iter().filter(|tool| ARGUMENTS.get(&tool.0).is_some()).collect();
    tools.sort_by(|left, right| left.0.cmp(&right.0));
    let tools = tools.into_iter().map(|(method, description)| schema(method, description.string().unwrap_or_default()));
    object([("tools", Json::Array(tools.collect()))])
}

fn shallow(data: &[u8]) -> Vec<u8> {
    let (mut depth, mut quoted, mut escaped) = (0_usize, false, false);
    let mut out = data.to_vec();
    out.retain(|&byte| {
        if quoted {
            quoted = escaped || byte != b'"';
            escaped = !escaped && byte == b'\\';
            return depth <= 4;
        }
        quoted = byte == b'"';
        match byte {
            b'{' | b'[' => {
                depth += 1;
                depth <= 5
            }
            b'}' | b']' => {
                let open = depth;
                depth = depth.saturating_sub(1);
                open <= 5
            }
            _ => depth <= 4,
        }
    });
    out
}

fn envelope(id: &Json, rest: impl IntoIterator<Item = (&'static str, Json)>) -> Json {
    object([("jsonrpc", text("2.0")), ("id", copy(id))].into_iter().chain(rest))
}

fn error(id: &Json, code: i64, message: &str) -> Json {
    envelope(id, [("error", object([("code", Json::from_i64(code)), ("message", text(message))]))])
}

pub(crate) fn respond(data: &[u8], initialized: bool) -> Option<Json> {
    let escaped = std::str::from_utf8(data).ok().map(|text| text.replace('\u{feff}', "\\ufeff"));
    let request = escaped.and_then(|text| json::parse(&shallow(text.as_bytes()))).filter(Json::is_container);
    let Some(request) = request else { return Some(error(&Json::Null, -32700, "Invalid JSON.")) };
    let method = request.get("method").and_then(Json::string);
    let (Some("2.0"), Some(method)) = (request.get("jsonrpc").and_then(Json::string), method) else {
        return Some(error(&Json::Null, -32600, "Invalid JSON-RPC request."));
    };
    let id = request.get("id")?;
    if !matches!(id, Json::String(_) | Json::Number(_)) {
        return Some(error(&Json::Null, -32600, "Invalid request id."));
    }
    let params = request.get("params").filter(|params| matches!(params, Json::Object(_)));
    let param = |name: &str| params.and_then(|params| params.get(name));
    let result = match method {
        "initialize" => {
            let Some(version) = param("protocolVersion").and_then(Json::string).filter(|_| !initialized) else {
                return Some(error(id, -32602, "Invalid initialization."));
            };
            let name = param("clientInfo").and_then(|info| info.get("name")).and_then(Json::string).unwrap_or("MCP client");
            let version = if VERSIONS.contains(&version) { version } else { VERSIONS[0] };
            let result = object([
                ("protocolVersion", text(version)),
                ("capabilities", object([("tools", object([]))])),
                ("serverInfo", object([("name", text("loom")), ("version", text("1"))])),
                ("instructions", text(INSTRUCTIONS)),
            ]);
            return Some(envelope(id, [("result", result), ("client", text(name))]));
        }
        "ping" => object([]),
        "tools/list" if initialized => tools(),
        "tools/call" if initialized => {
            let tool = param("name")
                .and_then(Json::string)
                .and_then(|name| name.strip_prefix("loom_"))
                .filter(|tool| ARGUMENTS.get(tool).is_some() && TOOLS.get(tool).is_some());
            let Some(tool) = tool else { return Some(error(id, -32602, "Unknown Loom tool.")) };
            if param("arguments").is_some_and(|arguments| !matches!(arguments, Json::Object(_))) {
                return Some(error(id, -32602, "Expected an arguments object."));
            }
            return Some(envelope(id, [("tool", text(tool))]));
        }
        _ => return Some(error(id, -32601, if initialized { "Unknown method." } else { "Initialize the server first." })),
    };
    Some(envelope(id, [("result", result)]))
}
