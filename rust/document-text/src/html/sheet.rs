use std::collections::BTreeMap;

use super::{
    css::Css,
    element::Look,
    is_name_byte, is_space,
    style::{BOLD, ITALIC, STRIKETHROUGH, UNDERLINE},
};

const MOST_CLASSES: usize = 4096;
const MOST_RULES_OF_A_CLASS: usize = 8;
const MOST_CLASSES_OF_AN_ELEMENT: usize = 16;

struct Rule {
    element: Vec<u8>,
    look: Look,
    order: usize,
}

/// The bold, italic, underline and strikethrough that `<style>` gives to `.class` and `element.class`, as Excel and
/// TextEdit write them.
#[derive(Default)]
pub(super) struct Sheet {
    classes: BTreeMap<Vec<u8>, Vec<Rule>>,
    count: usize,
    css: Css,
}

impl Sheet {
    pub fn is_empty(&self) -> bool {
        self.classes.is_empty()
    }

    pub fn read(&mut self, text: &[u8]) {
        let (mut start, mut cursor) = (0, 0);
        while let Some(&byte) = text.get(cursor) {
            if text[cursor..].starts_with(b"/*") {
                cursor = comment_end(text, cursor);
                start = cursor;
            } else if byte == b'{' {
                let end = block_end(text, cursor);
                self.add(&text[start..cursor], &text[cursor + 1..end]);
                cursor = end + 1;
                start = cursor;
            } else {
                cursor += 1;
                if byte == b';' || byte == b'}' {
                    start = cursor;
                }
            }
        }
    }

    pub fn apply(&self, element: &[u8], classes: &[u8], look: &mut Look) {
        let mut found: Vec<(bool, usize, Look)> = Vec::new();
        let names = classes.split(|&byte| is_space(byte)).filter(|name| !name.is_empty());
        for rule in names.take(MOST_CLASSES_OF_AN_ELEMENT).filter_map(|name| self.classes.get(name)).flatten() {
            if rule.element.is_empty() || rule.element.eq_ignore_ascii_case(element) {
                found.push((!rule.element.is_empty(), rule.order, rule.look));
            }
        }
        found.sort_unstable_by_key(|&(is_specific, order, _)| (is_specific, order));
        for (_, _, later) in found {
            *look = look.then(later);
        }
    }

    fn add(&mut self, selectors: &[u8], declarations: &[u8]) {
        let selectors = selectors.trim_ascii();
        let selectors = selectors.strip_prefix(b"<!--").unwrap_or(selectors);
        let selectors = selectors.strip_prefix(b"-->").unwrap_or(selectors);
        if selectors.starts_with(b"@") {
            return;
        }
        let mut look = None;
        for selector in selectors.split(|&byte| byte == b',') {
            let mut parts = selector.trim_ascii().split(|&byte| byte == b'.');
            let (Some(element), Some(class), None) = (parts.next(), parts.next(), parts.next()) else { continue };
            if class.is_empty() || !element.iter().chain(class).all(|&byte| is_name_byte(byte)) {
                continue;
            }
            let look = *look.get_or_insert_with(|| {
                let mut look = Look::NONE;
                self.css.apply(declarations, &mut look, &mut None);
                look.only(BOLD | ITALIC | UNDERLINE | STRIKETHROUGH)
            });
            if self.classes.len() >= MOST_CLASSES && !self.classes.contains_key(class) {
                continue;
            }
            let rules = self.classes.entry(class.to_vec()).or_default();
            self.count += 1;
            if let Some(rule) = rules.iter_mut().find(|rule| rule.element.eq_ignore_ascii_case(element)) {
                (rule.look, rule.order) = (rule.look.then(look), self.count);
            } else if rules.len() < MOST_RULES_OF_A_CLASS && look != Look::NONE {
                rules.push(Rule { element: element.to_vec(), look, order: self.count });
            }
        }
    }
}

fn comment_end(text: &[u8], start: usize) -> usize {
    let end = text[start + 2..].windows(2).position(|pair| pair == b"*/");
    end.map_or(text.len(), |end| start + 2 + end + 2)
}

fn block_end(text: &[u8], open: usize) -> usize {
    let mut depth = 0;
    let mut quote = None;
    let mut cursor = open;
    while let Some(&byte) = text.get(cursor) {
        if quote.is_some() {
            if byte == b'\\' {
                cursor += 1;
            } else if quote == Some(byte) || byte == b'\n' {
                quote = None;
            }
        } else if text[cursor..].starts_with(b"/*") {
            cursor = comment_end(text, cursor);
            continue;
        } else if byte == b'"' || byte == b'\'' {
            quote = Some(byte);
        } else if byte == b'{' {
            depth += 1;
        } else if byte == b'}' {
            depth -= 1;
            if depth == 0 {
                return cursor;
            }
        }
        cursor += 1;
    }
    text.len()
}
