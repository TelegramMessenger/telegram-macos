use super::tree::{Declaration, Declarations, Span, Texts, cost, cost_of_declarations};
use crate::memory::Error;
use crate::scan::{find_byte, is_space, trimmed};

const MOST_RULES: usize = 1 << 15;

struct Rule {
    name: Option<Span>,
    id: Option<Span>,
    classes: Vec<Span>,
    body: Declarations,
    order: u32,
    cost: usize,
    cost_of_a_class: usize,
}

type Key<'a> = (u8, &'a [u8]);

impl Rule {
    fn key<'a, T: AsRef<[u8]>>(&self, texts: &'a Texts<T>) -> Key<'a> {
        match (self.id, self.classes.last(), self.name) {
            (Some(id), _, _) => (b'#', texts.get(id)),
            (_, Some(&class), _) => (b'.', texts.get(class)),
            (_, _, Some(name)) => (0, texts.get(name)),
            _ => (b'*', b""),
        }
    }

    fn weight(&self) -> (bool, usize, bool, u32) {
        (self.id.is_some(), self.classes.len(), self.name.is_some(), self.order)
    }
}

pub struct Rules {
    rules: Vec<Rule>,
    pub only_classes: bool,
}

impl Rules {
    pub fn read(texts: &Texts<Vec<u8>>, place: Span, declarations: &mut Vec<Declaration>) -> Result<Self, Error> {
        let sheet = texts.get(place);
        let mut rules = Vec::new();
        let mut index = 0;
        while let Some(brace) = find_byte(sheet, index, b'{') {
            let head = &sheet[index..brace];
            let start = head.iter().rposition(|&byte| byte == b';').map_or(0, |mark| mark + 1);
            let (skipped, head) = trimmed(&head[start..]);
            let start = index + start + skipped;
            let mut depth = 1;
            index = brace + 1;
            while index < sheet.len() && depth > 0 {
                match sheet[index] {
                    b'{' => depth += 1,
                    b'}' => depth -= 1,
                    _ => {}
                }
                index += 1;
            }
            if head.starts_with(b"@") {
                continue;
            }
            let text = &sheet[brace + 1..if depth == 0 { index - 1 } else { index }];
            let body = Declarations::read(text, place.part(brace + 1, text), declarations);
            let cost = cost(text.len()) + cost_of_declarations(text);
            let mut from = start;
            for selector in head.split(|&byte| byte == b',') {
                let (skipped, name) = trimmed(selector);
                if let Some(rule) = rule(name, place.part(from + skipped, name), body, cost, rules.len() as u32) {
                    rules.push(rule);
                }
                if rules.len() > MOST_RULES {
                    return Err(Error::Refused);
                }
                from += selector.len() + 1;
            }
        }
        rules.sort_by(|first, second| first.key(texts).cmp(&second.key(texts)));
        let only_classes = rules.iter().all(|rule| rule.name.is_none() && rule.id.is_none() && rule.classes.len() == 1);
        Ok(Self { rules, only_classes })
    }

    pub fn is_empty(&self) -> bool {
        self.rules.is_empty()
    }

    pub fn for_class(
        &self,
        texts: &Texts<Vec<u8>>,
        class: &[u8],
        mut allows: impl FnMut(usize) -> bool,
    ) -> Option<impl ExactSizeIterator<Item = Declarations> + Clone> {
        let start = self.rules.partition_point(|rule| texts.get(rule.classes[0]) < class);
        let mut end = start;
        for rule in &self.rules[start..] {
            if texts.get(rule.classes[0]) != class {
                break;
            }
            if !allows(rule.cost + rule.cost_of_a_class) {
                return None;
            }
            end += 1;
        }
        Some(self.rules[start..end].iter().map(|rule| rule.body))
    }

    pub fn of(
        &self,
        texts: &Texts<Vec<u8>>,
        name: &[u8],
        id: Option<&[u8]>,
        classes: &[&[u8]],
        mut allows: impl FnMut(usize) -> bool,
    ) -> Option<Vec<Declarations>> {
        let mut found: Vec<&Rule> = Vec::new();
        let keys = [(b'*', &b""[..]), (0, name)].into_iter();
        let keys = keys.chain(classes.iter().map(|&class| (b'.', class))).chain(id.map(|id| (b'#', id)));
        for key in keys {
            let start = self.rules.partition_point(|rule| rule.key(texts) < key);
            for rule in self.rules[start..].iter().take_while(|rule| rule.key(texts) == key) {
                if !allows(rule.cost + rule.cost_of_a_class * classes.len()) {
                    return None;
                }
                let is_named = rule.name.is_none_or(|span| texts.get(span) == name);
                let has_id = rule.id.is_none_or(|span| Some(texts.get(span)) == id);
                if is_named && has_id && rule.classes.iter().all(|&class| classes.contains(&texts.get(class))) {
                    found.push(rule);
                }
            }
        }
        found.sort_by_key(|rule| rule.weight());
        found.dedup_by_key(|rule| rule.order);
        Some(found.into_iter().map(|rule| rule.body).collect())
    }
}

fn rule(selector: &[u8], place: Span, body: Declarations, cost: usize, order: u32) -> Option<Rule> {
    let is_refused = |&byte: &u8| is_space(byte) || matches!(byte, b'>' | b'+' | b'~' | b':' | b'[');
    if selector.is_empty() || selector.iter().any(is_refused) {
        return None;
    }
    let mut rule = Rule { name: None, id: None, classes: Vec::new(), body, order, cost, cost_of_a_class: 0 };
    let mut start = 0;
    while start < selector.len() {
        let length = selector[start + 1..].iter().position(|&byte| matches!(byte, b'.' | b'#'));
        let end = length.map_or(selector.len(), |length| start + 1 + length);
        let (name, rest) = (&selector[start..end], &selector[start + 1..end]);
        match selector[start] {
            b'.' => {
                rule.classes.push(place.part(start + 1, rest));
                rule.cost_of_a_class += self::cost(rest.len());
            }
            b'#' => rule.id = Some(place.part(start + 1, rest)),
            b'*' => {}
            _ => rule.name = Some(place.part(start, name)),
        }
        start = end;
    }
    let length = |span: Option<Span>| span.map_or(0, Span::length);
    rule.cost += self::cost(length(rule.name)) + self::cost(length(rule.id));
    Some(rule)
}
