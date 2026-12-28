use crate::Refusal;
use std::fmt::Write;

#[derive(Clone, Copy)]
pub enum Field<'a> {
    Text(&'a str),
    Bool(bool),
    List(&'a [&'a str]),
    Record(&'a [(&'a str, &'a str)]),
}

const ORDER: &[&str] = &[
    "kind",
    "name",
    "summary",
    "where",
    "context",
    "permission",
    "delivery",
    "use",
    "returns",
    "records",
    "points",
    "needs",
    "background",
    "admin",
    "status",
];

fn sort<T>(fields: &mut [(&str, T)], order: &[&str]) -> Result<(), Refusal> {
    if fields.iter().any(|(key, _)| !key.is_ascii()) {
        return Err(Refusal::TextComparison);
    }
    fields.sort_unstable_by_key(|(key, _)| (order.iter().position(|k| k == key).unwrap_or(order.len()), *key));
    if fields.windows(2).any(|p| p[0].0 == p[1].0) {
        return Err(Refusal::DuplicateField);
    }
    Ok(())
}

pub fn card_text(fields: &[(&str, Field<'_>)]) -> Result<String, Refusal> {
    let mut fields = fields.to_vec();
    sort(&mut fields, ORDER)?;
    let mut out = String::new();
    for (key, value) in fields {
        match value {
            Field::Text(text) => {
                let _ = writeln!(out, "{key}: {text}");
            }
            Field::Bool(flag) => {
                let _ = writeln!(out, "{key}: {flag}");
            }
            Field::List(items) => {
                let _ = writeln!(out, "{key}: {}", items.join(", "));
            }
            Field::Record(entries) => {
                let mut rows = entries.to_vec();
                sort(&mut rows, &[])?;
                for (name, text) in rows {
                    let _ = writeln!(out, "{key} {name}: {{{text}}}");
                }
            }
        }
    }
    out.pop();
    Ok(out)
}

pub fn contextual(example: &str) -> String {
    example.replace("\"peer:2:42\"", "context.peerId").replace("\"message:2:42:0:7\"", "context.messageId")
}

pub fn read_use(source: &str, example: &str) -> String {
    let leaf = source.rsplit('.').find(|s| !s.is_empty()).unwrap_or("data");
    contextual(&example.replace("state data = ", &format!("state {leaf} = ")))
}

pub fn first_sentences(text: &str, count: usize) -> Result<String, Refusal> {
    if !text.is_ascii() {
        return Err(Refusal::TextComparison);
    }
    if count == 1 {
        let end = text.as_bytes().windows(2)
            .position(|pair| pair[1] == b' ' && matches!(pair[0], b'.' | b'!' | b'?'))
            .map_or(text.len(), |at| at + 1);
        return Ok(text[..end].trim_matches([' ', '\t']).to_owned());
    }
    let mut out = Vec::new();
    let mut start = 0;
    for (i, pair) in text.as_bytes().windows(2).enumerate() {
        if out.len() == count {
            break;
        }
        if pair[1] == b' ' && matches!(pair[0], b'.' | b'!' | b'?') {
            out.push(text[start..=i].trim_matches([' ', '\t']));
            start = i + 2;
        }
    }
    let rest = text[start..].trim_matches([' ', '\t']);
    if out.len() < count && !rest.is_empty() {
        out.push(rest)
    }
    Ok(out.join(" "))
}
pub struct Parameter<'a> {
    pub name: &'a str,
    pub kind: &'a str,
    pub choices: &'a [&'a str],
    pub nullable: bool,
    pub omittable: bool,
}

pub fn signature(name: &str, parameters: &[Parameter<'_>]) -> String {
    let mut out = format!("{name}(");
    for (i, p) in parameters.iter().enumerate() {
        if i > 0 {
            out.push_str(", ");
        }
        if p.omittable {
            out.push('[')
        }
        out.push_str(p.name);
        out.push_str(": ");
        if (1..=14).contains(&p.choices.len()) {
            for (index, choice) in p.choices.iter().enumerate() {
                if index > 0 {
                    out.push('|');
                }
                out.push('"');
                out.push_str(choice);
                out.push('"');
            }
        } else {
            out.push_str(p.kind);
        }
        if p.nullable {
            out.push('?')
        }
        if p.omittable {
            out.push(']')
        }
    }
    out.push(')');
    out
}

pub fn images_line(forms: &[(&str, &str, &[&str])], max_pixels: usize) -> String {
    let mut line = String::new();
    for (i, (handle, shows, any_of)) in forms.iter().enumerate() {
        if i > 0 {
            line.push_str("; ")
        }
        let _ = write!(line, "Image({handle}) {shows} [{}]", any_of.join("|"));
    }
    let _ = write!(line, "; at most {max_pixels} px.");
    line
}
