use std::collections::HashMap;
use std::fmt::Write;
use std::sync::Arc;
use telegram_characters::{canonical, cluster_end, is_number};

#[derive(Debug, PartialEq, Eq)]
pub struct Component<'a> {
    pub name: &'a str,
    pub parameters: Vec<(&'a str, Option<&'a str>)>,
    pub definition: &'a str,
    pub line: usize,
    pub takes_content: bool,
    pub summary: Option<Arc<str>>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Constant<'a> {
    pub name: &'a str,
    pub value: &'a str,
    pub role: Option<&'a str>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Reference<'a> {
    pub components: Vec<Component<'a>>,
    pub constants: Vec<Constant<'a>>,
}

fn characters(text: &str) -> impl Iterator<Item = (usize, &str)> {
    let mut start = 0;
    std::iter::from_fn(move || {
        if start == text.len() {
            return None;
        }
        let i = start;
        start = cluster_end(text, i);
        Some((i, &text[i..start]))
    })
}

fn split<'a>(text: &'a str, mark: &'static str) -> impl Iterator<Item = &'a str> {
    let mut start = 0;
    characters(text).filter(move |&(_, c)| c == mark).map(|(i, _)| i).chain(std::iter::once(text.len())).filter_map(
        move |end| {
            let from = start;
            start = end + mark.len();
            (from < end).then(|| &text[from..end])
        },
    )
}

fn identifier(text: &str) -> &str {
    for (i, c) in characters(text) {
        let first = c.chars().next().unwrap();
        if c != "_" && !first.is_alphabetic() && !is_number(first) {
            return &text[..i];
        }
    }
    text
}

fn trim(text: &str) -> &str {
    text.trim_matches(|c| {
        matches!(c, '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}')
    })
}

fn assignment(text: &str) -> Option<(&str, Option<&str>)> {
    let mut start = 0;
    let mut value = None;
    let mut end = text.len();
    for (i, c) in characters(text) {
        if c != "=" {
            continue;
        }
        if i == start {
            start += 1;
        } else {
            end = i;
            if i + 1 < text.len() {
                value = Some(trim(&text[i + 1..]));
            }
            break;
        }
    }
    let name = trim(&text[start..end]);
    (!name.is_empty()).then_some((name, value))
}

fn parameters(text: &str) -> Vec<(&str, Option<&str>)> {
    let mut chars = characters(text);
    let mut result = Vec::new();
    if chars.next() != Some((0, "(")) {
        return result;
    }
    let mut start = 1;
    let mut depth = 0isize;
    let mut quoted = false;
    while let Some((i, c)) = chars.next() {
        match c {
            "\\" if quoted => {
                chars.next();
            }
            "\"" => quoted = !quoted,
            _ if quoted => {}
            "," | ")" if depth == 0 => {
                result.extend(assignment(&text[start..i]));
                if c == ")" {
                    break;
                }
                start = i + 1;
            }
            "(" | "[" | "{" => depth += 1,
            ")" | "]" | "}" => depth -= 1,
            _ => {}
        }
    }
    result
}

fn content(definition: &str) -> Option<bool> {
    fn blocked(c: Option<char>) -> Option<bool> {
        let Some(c) = c else { return Some(false) };
        if c.is_ascii() {
            Some(c.is_ascii_alphanumeric() || matches!(c, '.' | '_'))
        } else if c.is_alphabetic() || matches!(c, '\u{300}'..='\u{36f}' | '\u{200c}' | '\u{200d}') {
            Some(true)
        } else {
            None
        }
    }
    for (i, _) in definition.match_indices("content") {
        if !blocked(definition[..i].chars().next_back())? && !blocked(definition[i + 7..].chars().next())? {
            return Some(true);
        }
    }
    Some(false)
}

fn prefix<'a>(line: &'a str, prefix: &str) -> Option<&'a str> {
    let tail = line.strip_prefix(prefix)?;
    (cluster_end(line, prefix.len() - 1) == prefix.len()).then_some(tail)
}

fn source_lines(source: &str) -> impl Iterator<Item = (usize, usize, &str)> {
    source
        .match_indices('\n')
        .filter(|&(i, _)| !source[..i].ends_with('\r'))
        .map(|(i, _)| i)
        .chain(std::iter::once(source.len()))
        .enumerate()
        .scan(0, |offset, (i, end)| {
            let start = *offset;
            *offset = end + 1;
            Some((i + 1, start, &source[start..end]))
        })
}

pub fn reference<'a>(source: &'a str, docs: &'a str) -> Option<Reference<'a>> {
    let mut summaries = HashMap::new();
    let mut roles = HashMap::new();
    for row in split(docs, "\n").filter(|row| prefix(row, "| `").is_some()) {
        let cells: Vec<_> = split(row, "|").map(trim).collect();
        if cells.len() < 2 {
            continue;
        }
        let mut summary = None;
        for piece in split(cells[0], "`") {
            let name = identifier(piece);
            if name.starts_with(char::is_uppercase) {
                summaries
                    .entry(canonical(name))
                    .or_insert_with(|| summary.get_or_insert_with(|| Arc::<str>::from(cells[1..].join(" | "))).clone());
            }
        }
        let name = cells[0].trim_matches('`');
        if cells.len() >= 3 && name.starts_with(char::is_lowercase) && !characters(name).any(|(_, c)| c == "(") {
            roles.insert(canonical(name), cells[2]);
        }
    }
    let mut constants = Vec::new();
    for (_, _, line) in source_lines(source) {
        if let Some(text) = prefix(line, "let ")
            && let Some((name, Some(value))) = assignment(text)
            && identifier(name) == name
        {
            constants.push(Constant { name, value, role: roles.get(&canonical(name)).copied() });
        }
    }
    let mut components = Vec::new();
    let mut lines = source_lines(source);
    while let Some((line, start, first)) = lines.next() {
        let Some(header) = prefix(first, "component ") else { continue };
        let name = identifier(header);
        if !name.starts_with(char::is_uppercase) {
            continue;
        }
        let mut depth = 0isize;
        let mut opened = false;
        let mut end = source.len();
        for (_, at, part) in std::iter::once((line, start, first)).chain(&mut lines) {
            for (_, c) in characters(part) {
                match c {
                    "{" => {
                        opened = true;
                        depth += 1;
                    }
                    "}" => depth -= 1,
                    _ => {}
                }
            }
            if opened && depth <= 0 {
                end = at + part.len();
                break;
            }
        }
        let definition = &source[start..end];
        components.push(Component {
            name,
            parameters: parameters(&header[name.len()..]),
            definition,
            line,
            takes_content: content(definition)?,
            summary: summaries.get(&canonical(name)).cloned(),
        });
    }
    Some(Reference { components, constants })
}

impl Component<'_> {
    fn call(&self, minimal: bool) -> String {
        let mut out = self.name.to_owned();
        out.push('(');
        let mut separator = "";
        for &(name, default) in &self.parameters {
            if minimal && default.is_some() {
                continue;
            }
            out.push_str(separator);
            separator = ", ";
            out.push_str(name);
            if minimal {
                out.push_str(match name {
                    "id" => ": \"row\"",
                    "on" | "selected" | "enabled" | "checked" => ": true",
                    "count" | "value" | "page" | "index" => ": 0",
                    "items" | "titles" | "tabs" | "options" | "steps" => ": []",
                    _ => ": \"…\"",
                });
            } else if let Some(value) = default {
                out.push_str(": ");
                out.push_str(value);
            }
        }
        out.push(')');
        if self.takes_content {
            out.push_str(if minimal { " { Text(\"…\") }" } else { " { … }" });
        }
        out
    }

    pub fn signature(&self) -> String {
        self.call(false)
    }

    pub fn minimal_call(&self) -> String {
        self.call(true)
    }
}

impl Reference<'_> {
    pub fn markdown(&self) -> String {
        let mut out = String::from("# Telegram components (generated from the prelude)\n\n");
        out.push_str("Every screen sees these components and constants without an import. Each section gives the signature with defaults, what it does and draws, a minimal call and the definition. `loom_component(name)` adds real usages from Telegram's screens; the design topic says when to use which.\n\n");
        if !self.constants.is_empty() {
            out.push_str("## Constants\n\n");
            for constant in &self.constants {
                let name = constant.name;
                write!(out, "### {name}\n\n`let {name} = {}`", constant.value).unwrap();
                if let Some(role) = constant.role {
                    out.push_str(": ");
                    out.push_str(role);
                }
                write!(out, ". Use the name, not the number, wherever the value plays this role: a change to the constant (in the prelude, or `let {name} = …` in the user's components.loom) restyles every screen that uses it.\n\n").unwrap();
            }
        }
        out.push_str("## Components\n\n");
        for component in &self.components {
            write!(out, "### {}\n\n`{}`\n\n", component.name, component.signature()).unwrap();
            if let Some(summary) = &component.summary {
                out.push_str(&summary.replace("<br>", "\n"));
                out.push_str("\n\n");
            }
            write!(out, "Minimal call: `{}`\n\n```loom\n{}\n```\n\n", component.minimal_call(), component.definition)
                .unwrap();
        }
        out
    }
}
