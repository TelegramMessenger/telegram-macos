use super::tint::fraction;
use super::tree::{Declaration, Declarations, Span, Texts, Tree, cost, cost_of_declarations};
use super::words::Name;
use crate::memory::Error;
use crate::scan::{find_byte, is_space, trimmed, words};

const MOST_RULES: usize = 1 << 15;
const LONGEST_ANIMATION: usize = 256;

struct Rule {
    outer: Span,
    name: Option<Span>,
    id: Option<Span>,
    classes: Vec<Span>,
    is_root: bool,
    body: Declarations,
    weight: [usize; 4],
    cost: usize,
    cost_of_a_class: usize,
}

type Key<'a> = (u8, &'a [u8]);

impl Rule {
    fn key<'a, T: AsRef<[u8]>>(&self, texts: &'a Texts<T>) -> Key<'a> {
        match (self.id, self.classes.last(), self.name) {
            _ if self.is_root => (b':', b""),
            (Some(id), _, _) => (b'#', texts.get(id)),
            (_, Some(&class), _) => (b'.', texts.get(class)),
            (_, _, Some(name)) => (0, texts.get(name)),
            _ => (b'*', b""),
        }
    }

    fn is_inside(
        &self,
        tree: &Tree,
        top: usize,
        mut index: usize,
        mut allows: impl FnMut(usize) -> bool,
    ) -> Option<bool> {
        let mut outer = tree.text(self.outer);
        let mut again = None;
        while !outer.is_empty() {
            let Some(parent) = tree.elements()[index].parent().filter(|_| index != top) else {
                return Some(false);
            };
            let end = outer.iter().rposition(|&byte| !is_joint(byte)).map_or(0, |mark| mark + 1);
            let start = start_of_the_last_part(&outer[..end]);
            if !outer[end..].contains(&b'>') {
                again = Some((outer, parent));
            }
            let part = &outer[start..end];
            let [classes, id] = [Name::Class, Name::Id].map(|name| tree.attribute(parent, name));
            let classes = classes.unwrap_or_default();
            let count = part.iter().filter(|&&byte| byte == b'.').count();
            if !allows(cost(outer.len() - start) + count * cost(classes.len())) {
                return None;
            }
            let is_named = pieces(part).all(|piece| match piece[0] {
                b'.' => words(classes).any(|class| class == &piece[1..]),
                b'#' => id == Some(&piece[1..]),
                b'*' => true,
                b':' => parent == 0,
                _ => tree.text_of(parent) == piece,
            });
            if is_named {
                (outer, index) = (&outer[..start], parent);
            } else {
                let Some(place) = again else {
                    return Some(false);
                };
                (outer, index) = place;
            }
        }
        Some(true)
    }
}

pub struct Rules {
    rules: Vec<Rule>,
    ends: Vec<(Span, f32)>,
    pub only_classes: bool,
    pub sets_shapes: bool,
}

impl Rules {
    pub fn read(texts: &Texts<Vec<u8>>, place: Span, declarations: &mut Vec<Declaration>) -> Result<Self, Error> {
        let sheet = texts.get(place);
        let mut rules = Vec::new();
        let mut ends = Vec::new();
        let mut sets_shapes = false;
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
            let keyframes = b"@keyframes";
            if let Some(name) = head.get(keyframes.len()..).filter(|rest| {
                head[..keyframes.len()].eq_ignore_ascii_case(keyframes)
                    && rest.first().is_some_and(|&byte| is_space(byte))
            }) {
                let (skipped, name) = trimmed(name);
                let frames = &sheet[brace + 1..if depth == 0 { index - 1 } else { index }];
                if let Some(opacity) = last_opacity(frames) {
                    ends.push((place.part(start + keyframes.len() + skipped, name), opacity));
                }
                if ends.len() > MOST_RULES {
                    return Err(Error::Refused);
                }
            }
            if head.starts_with(b"@") {
                continue;
            }
            let text = &sheet[brace + 1..if depth == 0 { index - 1 } else { index }];
            let body = Declarations::read(text, place.part(brace + 1, text), true, declarations);
            sets_shapes |= body.sets_a_shape(declarations);
            let cost = cost(text.len()) + cost_of_declarations(text);
            let mut from = start;
            for selector in head.split(|&byte| byte == b',') {
                let (skipped, name) = trimmed(selector);
                if let Some(rule) = rule(name, place.part(from + skipped, name), body, cost, rules.len()) {
                    rules.push(rule);
                }
                if rules.len() > MOST_RULES {
                    return Err(Error::Refused);
                }
                from += selector.len() + 1;
            }
        }
        rules.sort_by(|first, second| first.key(texts).cmp(&second.key(texts)));
        let is_a_class =
            |rule: &Rule| rule.name.is_none() && rule.id.is_none() && rule.classes.len() == 1 && !rule.is_root;
        let only_classes = rules.iter().all(|rule| rule.outer.length() == 0 && is_a_class(rule));
        ends.sort_by(|first, second| texts.get(first.0).cmp(texts.get(second.0)));
        Ok(Self { rules, ends, only_classes, sets_shapes })
    }

    pub fn is_empty(&self) -> bool {
        self.rules.is_empty()
    }

    pub fn opacity_after(&self, texts: &Texts<Vec<u8>>, animation: &[u8]) -> Option<f32> {
        if animation.len() > LONGEST_ANIMATION {
            return None;
        }
        let mut after = None;
        let mut depth = 0i32;
        let is_between = move |&byte: &u8| {
            depth += i32::from(byte == b'(') - i32::from(byte == b')');
            byte == b',' && depth <= 0
        };
        for one in animation.split(is_between) {
            let has = |word: &[u8]| words(one).any(|it| it.eq_ignore_ascii_case(word));
            let is_turned = has(b"reverse") || has(b"alternate") || has(b"alternate-reverse");
            if !(has(b"forwards") || has(b"both")) || has(b"infinite") || is_turned {
                continue;
            }
            for name in words(one) {
                let end = self.ends.partition_point(|&(span, _)| texts.get(span) <= name);
                if let Some(&(span, opacity)) = self.ends[..end].last()
                    && texts.get(span) == name
                {
                    after = Some(opacity);
                }
            }
        }
        after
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
        tree: &Tree,
        top: usize,
        index: usize,
        classes: &[&[u8]],
        mut allows: impl FnMut(usize) -> bool,
    ) -> Option<Vec<Declarations>> {
        let (name, id) = (tree.text_of(index), tree.attribute(index, Name::Id));
        let mut found: Vec<&Rule> = Vec::new();
        let keys = [(b'*', &b""[..]), (0, name)].into_iter().chain((index == 0).then_some((b':', &b""[..])));
        let keys = keys.chain(classes.iter().map(|&class| (b'.', class))).chain(id.map(|id| (b'#', id)));
        for key in keys {
            let start = self.rules.partition_point(|rule| rule.key(texts) < key);
            for rule in self.rules[start..].iter().take_while(|rule| rule.key(texts) == key) {
                if !allows(rule.cost + rule.cost_of_a_class * classes.len()) {
                    return None;
                }
                let is_named = rule.name.is_none_or(|span| texts.get(span) == name);
                let has_id = rule.id.is_none_or(|span| Some(texts.get(span)) == id);
                let has_classes = rule.classes.iter().all(|&class| classes.contains(&texts.get(class)));
                if is_named && has_id && has_classes && rule.is_inside(tree, top, index, &mut allows)? {
                    found.push(rule);
                }
            }
        }
        found.sort_by_key(|rule| rule.weight);
        found.dedup_by_key(|rule| rule.weight);
        Some(found.into_iter().map(|rule| rule.body).collect())
    }
}

fn last_opacity(frames: &[u8]) -> Option<f32> {
    let mut last = None;
    for frame in frames.split(|&byte| byte == b'}') {
        let Some(brace) = find_byte(frame, 0, b'{') else {
            continue;
        };
        let is_the_end = |key: &[u8]| {
            let key = trimmed(key).1;
            key.eq_ignore_ascii_case(b"to") || key == b"100%"
        };
        if !frame[..brace].split(|&byte| byte == b',').any(is_the_end) {
            continue;
        }
        for part in frame[brace + 1..].split(|&byte| byte == b';') {
            if let Some(colon) = find_byte(part, 0, b':')
                && trimmed(&part[..colon]).1.eq_ignore_ascii_case(b"opacity")
            {
                last = fraction(trimmed(&part[colon + 1..]).1).or(last);
            }
        }
    }
    last
}

fn is_joint(byte: u8) -> bool {
    is_space(byte) || byte == b'>'
}

fn start_of_the_last_part(selector: &[u8]) -> usize {
    selector.iter().rposition(|&byte| is_joint(byte)).map_or(0, |mark| mark + 1)
}

fn pieces(part: &[u8]) -> impl Iterator<Item = &[u8]> {
    part.chunk_by(|_, byte| !matches!(byte, b'.' | b'#' | b':'))
}

fn rule(selector: &[u8], place: Span, body: Declarations, cost: usize, order: usize) -> Option<Rule> {
    let is_refused = |&byte: &u8| matches!(byte, b'+' | b'~' | b'[');
    let is_empty = |parts: &[u8]| trimmed(parts).1.is_empty();
    if selector.iter().any(is_refused) || selector.split(|&byte| byte == b'>').any(is_empty) {
        return None;
    }
    let mut weight = [0, 0, 0, order];
    for piece in selector.split(|&byte| is_joint(byte)).flat_map(pieces) {
        match piece[0] {
            b'#' => weight[0] += 1,
            b':' if !piece.eq_ignore_ascii_case(b":root") => return None,
            b'.' | b':' => weight[1] += 1,
            b'*' => {}
            _ => weight[2] += 1,
        }
    }
    let mut start = start_of_the_last_part(selector);
    let (outer, last) = selector.split_at(start);
    let outer = place.part(0, outer);
    let mut rule = Rule {
        outer,
        name: None,
        id: None,
        classes: Vec::new(),
        is_root: false,
        body,
        weight,
        cost,
        cost_of_a_class: 0,
    };
    for piece in pieces(last) {
        let rest = &piece[1..];
        match piece[0] {
            b'.' => {
                rule.classes.push(place.part(start + 1, rest));
                rule.cost_of_a_class += self::cost(rest.len());
            }
            b'#' => rule.id = Some(place.part(start + 1, rest)),
            b':' => rule.is_root = true,
            b'*' => {}
            _ => rule.name = Some(place.part(start, piece)),
        }
        start += piece.len();
    }
    let length = |span: Option<Span>| span.map_or(0, Span::length);
    rule.cost += self::cost(length(rule.name)) + self::cost(length(rule.id));
    Some(rule)
}
