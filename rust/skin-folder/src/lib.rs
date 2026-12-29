#![forbid(unsafe_code)]

pub mod components;
pub mod contracts;
mod json;
mod prelude;
mod write;

use json::{Object, Value, parse};
pub use prelude::styled_prelude;
use std::collections::BTreeMap;
use write::{dump, packed};

pub type Files = BTreeMap<String, String>;
pub type Versions = BTreeMap<String, i64>;

const PARTS: [&str; 4] = ["manifest.json", "theme.json", "style.json", "palette.json"];
const GROUPS: [(&str, &str, &str); 4] = [
    ("screens", "", ".loom"),
    ("replacements", "replacements/", ".loom"),
    ("components", "components/", ".loom"),
    ("icons", "icons/", ".svg"),
];

fn source(path: &str) -> Option<(&'static str, &str)> {
    for (group, directory, suffix) in GROUPS {
        let prefix = if directory.is_empty() {
            path.strip_prefix('/').unwrap_or(path)
        } else {
            let Some(prefix) = path.strip_prefix(directory) else {
                continue;
            };
            prefix
        };
        if let Some(name) = prefix.strip_suffix(suffix)
            && !name.contains('/')
            && !(suffix == ".loom" && (name.ends_with(".test") || name.ends_with(".mock")))
        {
            return Some((group, name));
        }
    }
    None
}

fn object<'a>(files: &'a Files, name: &str) -> Result<Object<'a>, String> {
    files.get(name).and_then(|text| parse(text)).ok_or_else(|| format!("Make {name} a JSON object."))
}

fn insert<'a>(map: &mut Object<'a>, group: &str, name: String, value: Value<'a>) {
    if let Some(Value::Object(entries)) = map.get_mut(group) {
        entries.insert(name, value);
    } else {
        map.insert(group.into(), Value::Object(Object::from([(name, value)])));
    }
}

fn parts<'a>(
    files: &'a Files,
    versions: &Versions,
    components: impl Iterator<Item = &'a str>,
) -> Result<Object<'a>, String> {
    if !files.contains_key("manifest.json") {
        return Err("Add manifest.json.".into());
    }
    let mut manifest = object(files, "manifest.json")?;
    let mut package = Object::new();
    if let Some(format) = manifest.remove("formatVersion") {
        package.insert("formatVersion".into(), format);
    }
    let mut names = components.peekable();
    if names.peek().is_some() {
        let explicit = manifest.remove("contracts");
        let present = explicit.is_some();
        let mut contracts = explicit.and_then(Value::object).unwrap_or_default();
        for name in names {
            if let Some(version) = versions.get(name) {
                contracts.entry(name.into()).or_insert_with(|| Value::Atom(version.to_string().into()));
            }
        }
        if present || !contracts.is_empty() {
            manifest.insert("contracts".into(), Value::Object(contracts));
        }
    }
    package.insert("manifest".into(), Value::Object(manifest));
    if files.contains_key("theme.json") {
        let mut theme = object(files, "theme.json")?;
        if let Some(slots) = theme.remove("slots") {
            package.insert("slots".into(), slots);
        }
        if !theme.is_empty() {
            package.insert("theme".into(), Value::Object(theme));
        }
    }
    if files.contains_key("style.json") || files.contains_key("palette.json") {
        let mut style = if files.contains_key("style.json") { object(files, "style.json")? } else { Object::new() };
        if files.contains_key("palette.json") {
            for (group, colors) in object(files, "palette.json")? {
                let Value::Object(colors) = colors else {
                    return Err("Use the palette.json groups loom, native.".into());
                };
                let mut native = Object::new();
                let target = match group.as_str() {
                    "loom" => &mut style,
                    "native" => {
                        if let Some(Value::Object(map)) = style.remove("palette") {
                            native = map;
                        }
                        &mut native
                    }
                    _ => return Err("Use the palette.json groups loom, native.".into()),
                };
                for (color, pair) in colors {
                    let failure = || format!("Give palette.json {group}.{color} day and night values.");
                    let pair = pair.object().ok_or_else(failure)?;
                    for (side, value) in pair {
                        if side != "day" && side != "night" {
                            return Err(failure());
                        }
                        insert(target, &side, color.clone(), value);
                    }
                }
                if group == "native" {
                    style.insert("palette".into(), Value::Object(native));
                }
            }
        }
        package.insert("style".into(), Value::Object(style));
    }
    Ok(package)
}

pub fn pack(files: &Files, versions: &Versions) -> Result<String, String> {
    let mut package = if files.contains_key("skin.json") {
        if PARTS.iter().any(|&name| files.contains_key(name)) {
            return Err(format!("Keep either skin.json or {}.", PARTS.join(", ")));
        }
        object(files, "skin.json")?
    } else {
        parts(
            files,
            versions,
            files.keys().filter_map(|path| match source(path) {
                Some(("components", name)) => Some(name),
                _ => None,
            }),
        )?
    };
    let mut capacity = 0;
    for (path, text) in files {
        if let Some((group, name)) = source(path) {
            insert(&mut package, group, name.into(), Value::String(text.as_str().into()));
            capacity += text.len();
        }
    }
    Ok(packed(package, capacity))
}

fn palette<'a>(style: &mut Object<'a>, group: &str, result: &mut Object<'a>) {
    let mut colors = Object::new();
    for side in ["day", "night"] {
        if let Some(Value::Object(entries)) = style.remove(side) {
            for (color, value) in entries {
                insert(&mut colors, &color, side.into(), value);
            }
        }
    }
    if !colors.is_empty() {
        result.insert(group.into(), Value::Object(colors));
    }
}

fn split_parts(package: &Object<'_>, files: &Files, versions: &Versions) -> Option<Files> {
    if package.keys().any(|k| !matches!(k.as_str(), "manifest" | "formatVersion" | "theme" | "style" | "slots")) {
        return None;
    }
    let mut manifest = package.get("manifest")?.clone().object()?;
    if let Some(Value::Object(mut pins)) = manifest.remove("contracts") {
        pins.retain(|name, v| {
            !files.contains_key(&format!("components/{name}.loom")) || versions.get(name).copied() != v.integer()
        });
        if !pins.is_empty() {
            manifest.insert("contracts".into(), Value::Object(pins));
        }
    }
    if let Some(format) = package.get("formatVersion") {
        manifest.insert("formatVersion".into(), format.clone());
    }
    let mut theme = package.get("theme").cloned().and_then(Value::object).unwrap_or_default();
    if let Some(slots) = package.get("slots") {
        theme.insert("slots".into(), slots.clone());
    }
    let mut style = package.get("style").cloned().and_then(Value::object).unwrap_or_default();
    let mut colors = Object::new();
    palette(&mut style, "loom", &mut colors);
    if let Some(Value::Object(mut native)) = style.remove("palette") {
        palette(&mut native, "native", &mut colors);
        if !native.is_empty() {
            style.insert("palette".into(), Value::Object(native));
        }
    }
    let mut output = Files::new();
    output.insert("manifest.json".into(), dump(manifest, true));
    for (name, value) in [("theme.json", theme), ("style.json", style), ("palette.json", colors)] {
        if !value.is_empty() {
            output.insert(name.into(), dump(value, false));
        }
    }
    let components = files.keys().filter_map(|p| p.strip_prefix("components/")?.strip_suffix(".loom"));
    let candidate = parts(&output, versions, components).ok()?;
    (candidate == *package).then_some(output)
}

pub fn split(text: &str, versions: &Versions) -> Result<Files, String> {
    let mut package = parse(text).ok_or("Supply a source-only .tgskin object.")?;
    let mut files = Files::new();
    let mut reversible = true;
    for (group, directory, suffix) in GROUPS {
        let Some(value) = package.remove(group) else {
            continue;
        };
        let Value::Object(entries) = value else {
            reversible = false;
            continue;
        };
        for (name, value) in entries {
            if name.is_empty()
                || name.starts_with('.')
                || !name.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
                || !matches!(value, Value::String(_))
            {
                return Err(format!("Rename {group} entry {name} to letters, digits, dots, dashes or underscores."));
            }
            let path = format!("{directory}{name}{suffix}");
            reversible &= source(&path).is_some();
            if let Value::String(text) = value {
                files.insert(path, text.into_owned());
            }
        }
    }
    if reversible && let Some(parts) = split_parts(&package, &files, versions) {
        files.extend(parts);
    } else {
        files.insert("skin.json".into(), dump(package, false));
    }
    Ok(files)
}
