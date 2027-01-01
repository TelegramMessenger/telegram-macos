use super::tree::{Declaration, Element, Texts};
use super::words::Name;
use crate::markup::Attribute;
use crate::number::starts_number;
use crate::scan::{byte, trimmed};

const LONGEST_NUMBER: usize = 32;
const MOST_OWN_ATTRIBUTES: usize = 127;

#[derive(Clone, Copy)]
enum Begin {
    At(f64),
    After { id: super::tree::Span, is_end: bool, offset: f64 },
    Unknown,
}

#[derive(Clone, Copy, PartialEq)]
enum Transform {
    Translate,
    Scale,
    Rotate,
    SkewX,
    SkewY,
}

impl Transform {
    fn of(word: &[u8]) -> Option<Self> {
        match word {
            b"translate" => Some(Self::Translate),
            b"scale" => Some(Self::Scale),
            b"rotate" => Some(Self::Rotate),
            b"skewX" => Some(Self::SkewX),
            b"skewY" => Some(Self::SkewY),
            _ => None,
        }
    }

    fn word(self) -> &'static str {
        match self {
            Self::Translate => "translate",
            Self::Scale => "scale",
            Self::Rotate => "rotate",
            Self::SkewX => "skewX",
            Self::SkewY => "skewY",
        }
    }

    fn numbers(self, value: &[u8]) -> Option<[f32; 3]> {
        let value = (value.len() <= LONGEST_NUMBER * 3).then_some(value)?;
        let mut numbers = [0.0_f32; 3];
        let mut count = 0;
        for part in value.split(|&byte| byte == b',' || byte.is_ascii_whitespace()).filter(|part| !part.is_empty()) {
            *numbers.get_mut(count)? = std::str::from_utf8(part).ok()?.parse().ok()?;
            count += 1;
        }
        let is_full = match self {
            Self::Translate | Self::Scale => count == 1 || count == 2,
            Self::Rotate => count == 1 || count == 3,
            Self::SkewX | Self::SkewY => count == 1,
        };
        if self == Self::Scale && count == 1 {
            numbers[1] = numbers[0];
        }
        (is_full && numbers.iter().all(|number| number.is_finite())).then_some(numbers)
    }

    fn changes_nothing(self, value: &[u8]) -> bool {
        self.numbers(value).is_some_and(|[x, y, _]| match self {
            Self::Scale => x == 1.0 && y == 1.0,
            Self::Translate => x == 0.0 && y == 0.0,
            Self::Rotate | Self::SkewX | Self::SkewY => x == 0.0,
        })
    }
}

#[derive(Clone, Copy)]
pub struct Animation {
    element: u32,
    parent: u32,
    name: Option<Name>,
    begin: Begin,
    duration: Option<f64>,
    is_set: bool,
    stays: bool,
    repeats: bool,
    loops: bool,
    transform: Option<Transform>,
    adds: bool,
    is_changed: bool,
    is_elsewhere: bool,
    first: Option<super::tree::Span>,
    last: Option<super::tree::Span>,
}

impl Animation {
    pub(super) fn read<'a>(
        element: u32,
        parent: u32,
        kind: &[u8],
        attributes: &[Attribute<'a>],
        texts: &mut Texts<&'a [u8]>,
    ) -> Self {
        let value = |key: &[u8]| attributes.iter().find(|attribute| attribute.name == key).map(Attribute::decoded);
        let is_set = kind == b"set";
        let duration = value(b"dur").and_then(|dur| clock(&dur)).filter(|&duration| duration > 0.0);
        let freezes = value(b"fill").is_some_and(|fill| *fill == *b"freeze");
        let endless = |key: &[u8]| value(key).is_some_and(|text| trimmed(&text).1 == b"indefinite");
        let begin = value(b"begin").map(|begin| {
            let begin = trimmed(&begin).1;
            let begin = trimmed(begin.strip_suffix(b";").unwrap_or(begin)).1;
            if let Some(time) = clock(begin) {
                return Begin::At(time);
            }
            for (word, is_end) in [(&b".end"[..], true), (b".begin", false)] {
                let Some(at) = begin.windows(word.len()).rposition(|part| part == word) else {
                    continue;
                };
                let rest = trimmed(&begin[at + word.len()..]).1;
                let offset = match byte(rest, 0) {
                    0 if rest.is_empty() => Some(0.0),
                    b'+' | b'-' => clock(rest),
                    _ => None,
                };
                if let Some(offset) = offset
                    && !begin.contains(&b';')
                {
                    let id = texts.add(&begin[..at]);
                    return Begin::After { id, is_end, offset };
                }
            }
            Begin::Unknown
        });
        let (first, last) = match value(b"values") {
            Some(values) => {
                let values = trimmed(&values).1;
                let values = values.strip_suffix(b";").unwrap_or(values);
                let first = values.split(|&byte| byte == b';').next().unwrap_or(values);
                let last = values.rsplit(|&byte| byte == b';').next().unwrap_or(values);
                (Some(texts.add(trimmed(first).1)), Some(texts.add(trimmed(last).1)))
            }
            None => (
                value(b"from").map(|from| texts.add(trimmed(&from).1)),
                value(b"to").map(|to| texts.add(trimmed(&to).1)),
            ),
        };
        let transform = (kind == b"animateTransform")
            .then(|| value(b"type").map_or(Some(Transform::Translate), |word| Transform::of(trimmed(&word).1)))
            .flatten();
        let has_start = value(b"from").is_some() || value(b"values").is_some();
        let adds = transform.is_some() && has_start && value(b"additive").is_some_and(|additive| *additive == *b"sum");
        Self {
            element,
            parent,
            name: value(b"attributeName").and_then(|name| Name::of(&name)),
            begin: begin.unwrap_or(Begin::At(0.0)),
            duration,
            is_set,
            stays: freezes || (is_set && value(b"dur").is_none()),
            repeats: value(b"repeatCount").is_some() || value(b"repeatDur").is_some(),
            loops: endless(b"repeatCount") || endless(b"repeatDur"),
            transform,
            adds,
            is_changed: [&b"additive"[..], b"accumulate", b"end", b"min", b"max", b"by"]
                .iter()
                .filter(|&&key| transform.is_none() || key != b"additive")
                .any(|key| value(key).is_some()),
            is_elsewhere: attributes
                .iter()
                .any(|attribute| attribute.name == b"href" || attribute.name.ends_with(b":href")),
            first,
            last,
        }
    }

    fn length(&self) -> Option<f64> {
        self.duration.filter(|_| !self.repeats && !self.is_changed)
    }

    fn is_shape(&self) -> bool {
        matches!(self.name, Some(Name::D | Name::R | Name::Cx | Name::Cy))
    }
}

fn clock(text: &[u8]) -> Option<f64> {
    let text = trimmed(text).1;
    let (sign, text) = match byte(text, 0) {
        b'-' => (-1.0, trimmed(&text[1..]).1),
        b'+' => (1.0, trimmed(&text[1..]).1),
        _ => (1.0, text),
    };
    let units = [(&b"ms"[..], 0.001), (b"min", 60.0), (b"s", 1.0), (b"h", 3600.0)];
    let unit = units.iter().find_map(|&(unit, scale)| Some((text.strip_suffix(unit)?, scale)));
    let (text, scale) = unit.unwrap_or((text, 1.0));
    if text.len() > LONGEST_NUMBER || !starts_number(byte(text, 0)) {
        return None;
    }
    let number = std::str::from_utf8(text).ok()?.parse::<f64>().ok()?;
    number.is_finite().then_some(sign * scale * number)
}

fn begins(animations: &[Animation], texts: &Texts<Vec<u8>>, ids: &[(super::tree::Span, u32)]) -> Vec<Option<f64>> {
    let target = |id| {
        let found = ids.binary_search_by_key(&texts.get(id), |&(id, _)| texts.get(id)).ok()?;
        animations.binary_search_by_key(&ids[found].1, |animation| animation.element).ok()
    };
    let mut times = vec![None; animations.len()];
    let mut is_seen = vec![false; animations.len()];
    let mut chain = Vec::new();
    for start in 0..animations.len() {
        let mut next = Some(start);
        while let Some(index) = next.filter(|&index| !is_seen[index]) {
            is_seen[index] = true;
            chain.push(index);
            next = match animations[index].begin {
                Begin::After { id, .. } => target(id),
                _ => None,
            };
        }
        while let Some(index) = chain.pop() {
            times[index] = match animations[index].begin {
                Begin::At(time) => Some(time),
                Begin::After { id, is_end, offset } => target(id).and_then(|other| {
                    let length = if is_end { animations[other].length()? } else { 0.0 };
                    Some(times[other]? + length + offset)
                }),
                Begin::Unknown => None,
            };
        }
    }
    times
}

fn end_value(group: &[(usize, f64)], animations: &[Animation], texts: &Texts<Vec<u8>>) -> Option<super::tree::Span> {
    let mut frozen = None;
    let mut looped = None;
    for &(index, _) in group {
        let animation = &animations[index];
        if animation.is_changed {
            return None;
        }
        if animation.loops {
            looped = Some(animation.first);
        } else if animation.stays {
            let is_known = !animation.repeats && (animation.is_set || animation.duration.is_some());
            frozen = animation.last.filter(|_| is_known);
            looped = None;
        } else if !animation.is_set && animation.duration.is_none() {
            return None;
        }
    }
    let frozen = frozen?;
    match looped.flatten() {
        Some(first) if texts.get(first) != texts.get(frozen) => None,
        _ => Some(frozen),
    }
}

pub(super) fn show_end_shapes(
    animations: &[Animation],
    elements: &mut [Element],
    declarations: &mut Vec<Declaration>,
    texts: &Texts<Vec<u8>>,
    ids: &[(super::tree::Span, u32)],
) {
    if !animations.iter().any(Animation::is_shape) {
        return;
    }
    let times = begins(animations, texts, ids);
    let mut shapes: Vec<(usize, Option<f64>)> = (0..animations.len())
        .filter(|&index| animations[index].is_shape())
        .map(|index| (index, times[index]))
        .collect();
    let key = |index: usize| (animations[index].parent, animations[index].name.map(Name::word));
    shapes.sort_by(|&(one, first), &(other, second)| {
        let time = first.unwrap_or(0.0).total_cmp(&second.unwrap_or(0.0));
        key(one).cmp(&key(other)).then(time).then(one.cmp(&other))
    });
    let is_elsewhere = |name| animations.iter().any(|animation| animation.is_elsewhere && animation.name == name);
    let moved = [Name::D, Name::R, Name::Cx, Name::Cy].map(|name| (name, is_elsewhere(Some(name))));
    let mut group = Vec::new();
    for members in shapes.chunk_by(|&(one, _), &(other, _)| key(one) == key(other)) {
        let animation = &animations[members[0].0];
        let (Some(name), Some(element)) = (animation.name, elements.get_mut(animation.parent as usize)) else {
            continue;
        };
        group.clear();
        group.extend(members.iter().filter_map(|&(index, time)| Some((index, time?))));
        if group.len() < members.len() || moved.contains(&(name, true)) {
            continue;
        }
        let Some(value) = end_value(&group, animations, texts) else {
            continue;
        };
        let text = texts.get(value);
        let is_number = || {
            let text = (text.len() <= LONGEST_NUMBER).then_some(text)?;
            std::str::from_utf8(text).ok()?.parse::<f32>().ok()
        };
        if text.is_empty() || (name != Name::D && is_number().is_none()) {
            continue;
        }
        let shown = Declaration::new(name, value);
        let own = element.own();
        match declarations[own.clone()].iter().position(|declaration| declaration.name == name) {
            Some(place) if place < MOST_OWN_ATTRIBUTES => declarations[own.start + place] = shown,
            None if own.len() < MOST_OWN_ATTRIBUTES => element.add_own(declarations, shown),
            _ => {}
        }
    }
}

fn end_transform<'a>(
    group: &[(usize, Option<f64>)],
    animations: &[Animation],
    texts: &'a Texts<Vec<u8>>,
) -> Option<(bool, Vec<(Transform, &'a [u8])>)> {
    let mut frozen = Vec::new();
    let mut replaces = false;
    let mut is_known = true;
    let mut loops: Vec<&Animation> = Vec::new();
    for &(index, time) in group {
        let animation = &animations[index];
        time?;
        let Some(transform) = animation.transform else {
            continue;
        };
        if animation.is_changed {
            return None;
        }
        if animation.loops {
            loops.push(animation);
        } else if animation.stays {
            if !animation.adds {
                frozen.clear();
                loops.clear();
                (replaces, is_known) = (true, true);
            }
            let value = animation.last.map(|last| texts.get(last));
            match value.filter(|value| transform.numbers(value).is_some()) {
                Some(value) if !animation.repeats && animation.duration.is_some() => frozen.push((transform, value)),
                _ => is_known = false,
            }
        } else if animation.duration.is_none() {
            return None;
        }
    }
    let starts_as_shown = loops.iter().all(|animation| {
        let (Some(transform), Some(first)) = (animation.transform, animation.first) else {
            return false;
        };
        let first = texts.get(first);
        if animation.adds {
            transform.changes_nothing(first)
        } else {
            let numbers = transform.numbers(first);
            replaces && matches!(frozen[..], [(shown, value)] if shown == transform && numbers == shown.numbers(value))
        }
    });
    (is_known && starts_as_shown && !frozen.is_empty()).then_some((replaces, frozen))
}

pub(super) fn show_end_transforms(
    animations: &[Animation],
    elements: &mut [Element],
    declarations: &mut Vec<Declaration>,
    texts: &mut Texts<Vec<u8>>,
    ids: &[(super::tree::Span, u32)],
) {
    let is_transform = |animation: &Animation| animation.name == Some(Name::Transform) && animation.transform.is_some();
    let is_kept = |animation: &Animation| is_transform(animation) && animation.stays && !animation.loops;
    if !animations.iter().any(is_kept)
        || animations.iter().any(|animation| is_transform(animation) && animation.is_elsewhere)
    {
        return;
    }
    let times = begins(animations, texts, ids);
    let mut moves: Vec<(usize, Option<f64>)> = (0..animations.len())
        .filter(|&index| is_transform(&animations[index]))
        .map(|index| (index, times[index]))
        .collect();
    moves.sort_by(|&(one, first), &(other, second)| {
        let time = first.unwrap_or(0.0).total_cmp(&second.unwrap_or(0.0));
        animations[one].parent.cmp(&animations[other].parent).then(time).then(one.cmp(&other))
    });
    for group in moves.chunk_by(|&(one, _), &(other, _)| animations[one].parent == animations[other].parent) {
        let Some(element) = elements.get_mut(animations[group[0].0].parent as usize) else {
            continue;
        };
        let Some((replaces, frozen)) = end_transform(group, animations, texts) else {
            continue;
        };
        let own = element.own();
        let place = declarations[own.clone()].iter().position(|declaration| declaration.name == Name::Transform);
        let mut shown = Vec::new();
        if let Some(place) = place.filter(|_| !replaces) {
            shown.extend_from_slice(texts.get(declarations[own.start + place].value()));
        }
        for (transform, value) in frozen {
            shown.push(b' ');
            shown.extend_from_slice(transform.word().as_bytes());
            shown.push(b'(');
            shown.extend_from_slice(value);
            shown.push(b')');
        }
        if shown.len() >= 1 << 24 {
            continue;
        }
        let shown = Declaration::new(Name::Transform, texts.add(trimmed(&shown).1));
        match place {
            Some(place) => declarations[own.start + place] = shown,
            None => element.add_own(declarations, shown),
        }
    }
}
