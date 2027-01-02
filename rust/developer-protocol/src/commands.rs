use crate::{Json, object, pairs, resource, text};
use std::sync::LazyLock;

static COMMANDS: LazyLock<Json> = LazyLock::new(|| resource(include_str!("Commands.json")));

pub(crate) fn usage() -> String {
    let mut commands: Vec<_> = pairs(Some(&COMMANDS)).iter().collect();
    commands.sort_by(|left, right| left.0.cmp(&right.0));
    let mut lines = vec!["loom dev pair --name <name>".to_owned()];
    for (command, spec) in commands {
        let mut line = format!("loom dev {command}");
        for field in spec.string().unwrap_or_default().split_whitespace().skip(1) {
            match field.strip_suffix('?') {
                Some(name) => line += &format!(" [{name}]"),
                None => line += &format!(" <{field}>"),
            }
        }
        lines.push(line);
    }
    lines.push("Source, edits and base64 take file paths. Add --dry-run to check an edit, --fix to check for the certain repairs, --json for JSON and --name to select a paired tool.".to_owned());
    lines.push("loom mcp [--name <name>]".to_owned());
    lines.join("\n")
}

pub(crate) fn parse(words: &[&str]) -> Option<Json> {
    let first = words.first()?;
    let head = if words.len() > 1 && COMMANDS.get(&words[..2].join(" ")).is_some() { 2 } else { 1 };
    if first.chars().any(char::is_whitespace) {
        return None;
    }
    let mut spec = COMMANDS.get(&words[..head].join(" "))?.string()?.split_whitespace();
    let method = spec.next()?;
    let fields: Vec<&str> = spec.collect();
    let values = &words[head..];
    if !fields.get(values.len()..)?.iter().all(|field| field.ends_with('?')) {
        return None;
    }
    let given = fields
        .iter()
        .zip(values)
        .map(|(field, value)| Json::Array(vec![text(field.trim_end_matches('?')), text(value)]))
        .collect();
    Some(object([("method", text(method)), ("fields", Json::Array(given))]))
}
