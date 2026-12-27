use crate::{Error, Error::InvalidXml, RulesReader};

type Result<T> = std::result::Result<T, Error>;

fn space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\r')
}

fn valid(c: char) -> bool {
    (c >= ' ' || space(c)) && !matches!(c, '\u{fffe}' | '\u{ffff}')
}

fn entity(s: &str) -> Result<char> {
    match s {
        "amp" => Ok('&'),
        "lt" => Ok('<'),
        "gt" => Ok('>'),
        "quot" => Ok('"'),
        "apos" => Ok('\''),
        _ => {
            let (digits, radix) = if let Some(hex) = s.strip_prefix("#x") {
                (hex, 16)
            } else {
                (s.strip_prefix('#').ok_or(InvalidXml)?, 10)
            };
            if digits.starts_with('+') {
                return Err(InvalidXml);
            }
            u32::from_str_radix(digits, radix)
                .ok()
                .and_then(char::from_u32)
                .filter(|&c| valid(c))
                .ok_or(InvalidXml)
        }
    }
}

fn decode(mut s: &str, mut output: Option<&mut String>) -> Result<()> {
    while let Some((prefix, tail)) = s.split_once('&') {
        let (reference, rest) = tail.split_once(';').ok_or(InvalidXml)?;
        let c = entity(reference)?;
        if let Some(out) = &mut output {
            out.push_str(prefix);
            out.push(c);
        }
        s = rest;
    }
    if let Some(out) = output {
        out.push_str(s);
    }
    Ok(())
}

fn name(input: &str) -> Result<(&str, &str)> {
    let first = input.chars().next().ok_or(InvalidXml)?;
    if !matches!(first, '_' | ':') && !first.is_alphabetic() {
        return Err(InvalidXml);
    }
    let end = input
        .find(|c: char| !matches!(c, '_' | ':' | '-' | '.') && !c.is_alphanumeric())
        .unwrap_or(input.len());
    Ok(input.split_at(end))
}

fn quoted(input: &str) -> Result<(&str, &str)> {
    let quote = input.chars().next().ok_or(InvalidXml)?;
    if !matches!(quote, '"' | '\'') {
        return Err(InvalidXml);
    }
    input[1..].split_once(quote).ok_or(InvalidXml)
}

fn attribute(input: &str) -> Result<(&str, &str, &str)> {
    if !input.starts_with(space) {
        return Err(InvalidXml);
    }
    let (key, tail) = name(input.trim_start_matches(space))?;
    let tail = tail
        .trim_start_matches(space)
        .strip_prefix('=')
        .ok_or(InvalidXml)?;
    let (value, rest) = quoted(tail.trim_start_matches(space))?;
    if value.contains('<') {
        return Err(InvalidXml);
    }
    decode(value, None)?;
    Ok((key, value, rest))
}

fn attributes(mut input: &str) -> Result<(bool, &str)> {
    let mut keys = std::collections::HashSet::new();
    loop {
        let next = input.trim_start_matches(space);
        if let Some(rest) = next.strip_prefix('>') {
            return Ok((false, rest));
        }
        if let Some(rest) = next.strip_prefix("/>") {
            return Ok((true, rest));
        }
        let (key, _, rest) = attribute(input)?;
        if !keys.insert(key) {
            return Err(InvalidXml);
        }
        input = rest;
    }
}

fn declaration(mut input: &str) -> Result<()> {
    let mut version = false;
    let mut encoding = false;
    let mut standalone = false;
    while !input.trim_start_matches(space).is_empty() {
        let (key, value, rest) = attribute(input)?;
        match key {
            "version" if !version && matches!(value, "1.0" | "1.1") => version = true,
            "encoding"
                if version && !encoding && !standalone && value.eq_ignore_ascii_case("utf-8") =>
            {
                encoding = true
            }
            "standalone" if version && !standalone && matches!(value, "yes" | "no") => {
                standalone = true
            }
            _ => return Err(InvalidXml),
        }
        input = rest;
    }
    version.then_some(()).ok_or(InvalidXml)
}

pub(super) fn read(input: &str, reader: &mut RulesReader) -> Result<()> {
    let input = input.strip_prefix('\u{feff}').unwrap_or(input);
    let mut rest = input;
    let mut path = Vec::new();
    let mut text = String::new();
    let mut root = false;
    let mut doctype = false;
    while let Some((prefix, tag)) = rest.split_once('<') {
        if path.is_empty() && !prefix.trim_matches(space).is_empty() || prefix.contains("]]>") {
            return Err(InvalidXml);
        }
        let capture = matches!(path.last(), Some(&"name" | &"iso639Id"));
        decode(prefix, capture.then_some(&mut text))?;
        if let Some(comment) = tag.strip_prefix("!--") {
            let (_, end) = comment.split_once("--").ok_or(InvalidXml)?;
            rest = end.strip_prefix('>').ok_or(InvalidXml)?;
        } else if let Some(data) = tag.strip_prefix("![CDATA[") {
            if path.is_empty() {
                return Err(InvalidXml);
            }
            let (content, tail) = data.split_once("]]>").ok_or(InvalidXml)?;
            if capture {
                text.push_str(content);
            }
            rest = tail;
        } else if let Some(instruction) = tag.strip_prefix('?') {
            let (target, tail) = name(instruction)?;
            let (content, end) = tail.split_once("?>").ok_or(InvalidXml)?;
            if !content.is_empty() && !content.starts_with(space) {
                return Err(InvalidXml);
            }
            if target.eq_ignore_ascii_case("xml") {
                if rest.len() != input.len() || target != "xml" {
                    return Err(InvalidXml);
                }
                declaration(content)?;
            }
            rest = end;
        } else if let Some(decl) = tag.strip_prefix("!DOCTYPE ") {
            if root || doctype {
                return Err(InvalidXml);
            }
            doctype = true;
            let tail = decl
                .trim_start_matches(space)
                .strip_prefix("xkbConfigRegistry")
                .ok_or(InvalidXml)?
                .trim_start_matches(space);
            let tail = if let Some(system) = tail.strip_prefix("SYSTEM ") {
                quoted(system.trim_start_matches(space))?
                    .1
                    .trim_start_matches(space)
            } else {
                tail
            };
            rest = tail.strip_prefix('>').ok_or(InvalidXml)?;
        } else if let Some(close) = tag.strip_prefix('/') {
            let (key, tail) = name(close)?;
            rest = tail
                .trim_start_matches(space)
                .strip_prefix('>')
                .ok_or(InvalidXml)?;
            if path.pop() != Some(key) {
                return Err(InvalidXml);
            }
            reader.finish(&path, key, &text);
            text.clear();
        } else {
            let (key, tail) = name(tag)?;
            let (empty, tail) = attributes(tail)?;
            rest = tail;
            if path.is_empty() {
                if root {
                    return Err(InvalidXml);
                }
                root = true;
            }
            text.clear();
            if !empty {
                reader.begin(key);
                path.push(key);
            }
        }
        if !tag[..tag.len() - rest.len()].chars().all(valid) || !prefix.chars().all(valid) {
            return Err(InvalidXml);
        }
    }
    if !path.is_empty() || !root || !rest.trim_matches(space).is_empty() {
        return Err(InvalidXml);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numeric_references_must_be_xml_characters() {
        assert_eq!(entity("#x1f600"), Ok('😀'));
        for bad in [
            "#0", "#xD800", "#x110000", "#xFFFF", "#+1", "#", "#x", "unknown",
        ] {
            assert_eq!(entity(bad), Err(InvalidXml));
        }
    }
}
