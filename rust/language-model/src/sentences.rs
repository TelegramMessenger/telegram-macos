use crate::properties::{ALPHABETIC, DECIMAL, LOWER, UPPER, flags, has_case};
use crate::words::Script;
use std::ops::Range;
use telegram_characters::cluster_end;

fn changes(a: char, b: char) -> bool {
    if flags(a) & ALPHABETIC == 0 || flags(b) & ALPHABETIC == 0 {
        return false;
    }
    let (Some(left), Some(right)) = (Script::of(a), Script::of(b)) else { return false };
    use Script::*;
    left != right && !matches!((left, right), (Han, Kana | Bopomofo) | (Kana | Bopomofo, Han))
}

fn address(text: &str) -> bool {
    let mut previous = false;
    let mut dot = false;
    let mut start = 0;
    while start < text.len() {
        let c = text[start..].chars().next().unwrap();
        if "@#:/\\＠＃：／＼".contains(c) {
            return true;
        }
        let part = flags(c) & (ALPHABETIC | DECIMAL) != 0;
        if dot && part {
            return true;
        }
        dot = previous && ".．。｡".contains(c);
        previous = part;
        start = cluster_end(text, start);
    }
    false
}

fn period(c: char) -> bool {
    matches!(c, '.' | '．')
}

fn exclaims(c: char) -> bool {
    matches!(c, '!' | '?' | '‼' | '⁇' | '⁈' | '⁉')
}

fn spaced(c: char) -> bool {
    period(c) || exclaims(c) || c == '…'
}
fn mark(c: char) -> bool {
    spaced(c)
        || !c.is_ascii()
            && matches!(
                c,
                '\u{589}'
                    | '\u{61f}'
                    | '\u{6d4}'
                    | '\u{700}'..='\u{702}'
                    | '\u{7f9}'
                    | '\u{964}'..='\u{965}'
                    | '\u{f0d}'
                    | '\u{104b}'
                    | '\u{1362}'
                    | '\u{1367}'..='\u{1368}'
                    | '\u{166e}'
                    | '\u{17d4}'..='\u{17d5}'
                    | '\u{1803}'
                    | '\u{1809}'
                    | '\u{1944}'..='\u{1945}'
                    | '\u{1b5e}'..='\u{1b5f}'
                    | '\u{1c7e}'..='\u{1c7f}'
                    | '\u{203d}'
                    | '\u{2e2e}'
                    | '\u{2e3c}'
                    | '\u{3002}'
                    | '\u{a4ff}'
                    | '\u{a60e}'..='\u{a60f}'
                    | '\u{a6f3}'
                    | '\u{a6f7}'
                    | '\u{a876}'..='\u{a877}'
                    | '\u{a8ce}'..='\u{a8cf}'
                    | '\u{a92f}'
                    | '\u{a9c8}'..='\u{a9c9}'
                    | '\u{aa5d}'..='\u{aa5f}'
                    | '\u{aaf0}'..='\u{aaf1}'
                    | '\u{abeb}'
                    | '\u{fe12}'
                    | '\u{fe15}'..='\u{fe16}'
                    | '\u{fe52}'
                    | '\u{fe56}'..='\u{fe57}'
                    | '\u{ff01}'
                    | '\u{ff1f}'
                    | '\u{ff61}'
                    | '\u{11141}'..='\u{11143}'
            )
}
fn closing(c: char) -> bool {
    if c.is_ascii() {
        return matches!(c, '"' | '\'' | ')' | ']' | '}');
    }
    matches!(
        c,
        '\u{ab}'
            | '\u{bb}'
            | '\u{f3b}'
            | '\u{f3d}'
            | '\u{169c}'
            | '\u{2018}'..='\u{2019}'
            | '\u{201c}'..='\u{201d}'
            | '\u{2039}'..='\u{203a}'
            | '\u{2046}'
            | '\u{207e}'
            | '\u{208e}'
            | '\u{2309}'
            | '\u{230b}'
            | '\u{232a}'
            | '\u{27c6}'
            | '\u{27e7}'
            | '\u{27e9}'
            | '\u{27eb}'
            | '\u{27ed}'
            | '\u{27ef}'
            | '\u{2984}'
            | '\u{2986}'
            | '\u{2988}'
            | '\u{298a}'
            | '\u{298c}'
            | '\u{298e}'
            | '\u{2990}'
            | '\u{2992}'
            | '\u{2994}'
            | '\u{2996}'
            | '\u{2998}'
            | '\u{29d9}'
            | '\u{29db}'
            | '\u{29fd}'
            | '\u{2e03}'
            | '\u{2e05}'
            | '\u{2e0a}'
            | '\u{2e0d}'
            | '\u{2e1d}'
            | '\u{2e21}'
            | '\u{2e23}'
            | '\u{2e25}'
            | '\u{2e27}'
            | '\u{2e29}'
            | '\u{2e56}'
            | '\u{2e58}'
            | '\u{2e5a}'
            | '\u{2e5c}'
            | '\u{3009}'
            | '\u{300b}'
            | '\u{300d}'
            | '\u{300f}'
            | '\u{3011}'
            | '\u{3015}'
            | '\u{3017}'
            | '\u{3019}'
            | '\u{301b}'
            | '\u{301e}'..='\u{301f}'
            | '\u{fd3e}'
            | '\u{fe18}'
            | '\u{fe36}'
            | '\u{fe38}'
            | '\u{fe3a}'
            | '\u{fe3c}'
            | '\u{fe3e}'
            | '\u{fe40}'
            | '\u{fe42}'
            | '\u{fe44}'
            | '\u{fe48}'
            | '\u{fe5a}'
            | '\u{fe5c}'
            | '\u{fe5e}'
            | '\u{ff09}'
            | '\u{ff3d}'
            | '\u{ff5d}'
            | '\u{ff60}'
            | '\u{ff63}'
    )
}
fn emoji(c: char) -> bool {
    matches!(
        c,
        '\u{231a}'..='\u{231b}'
            | '\u{23e9}'..='\u{23ec}'
            | '\u{23f0}'
            | '\u{23f3}'
            | '\u{25fd}'..='\u{25fe}'
            | '\u{2600}'..='\u{27bf}'
            | '\u{2b1b}'..='\u{2b1c}'
            | '\u{2b50}'
            | '\u{2b55}'
            | '\u{1f004}'
            | '\u{1f0cf}'
            | '\u{1f18e}'
            | '\u{1f191}'..='\u{1f19a}'
            | '\u{1f1e6}'..='\u{1f1ff}'
            | '\u{1f201}'
            | '\u{1f21a}'
            | '\u{1f22f}'
            | '\u{1f232}'..='\u{1f236}'
            | '\u{1f238}'..='\u{1f23a}'
            | '\u{1f250}'..='\u{1f251}'
            | '\u{1f300}'..='\u{1faff}'
    )
}
fn line(c: char) -> bool {
    matches!(c, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

pub fn sentences(text: &str) -> Vec<Range<usize>> {
    let mut places = Vec::new();
    let ascii = text.is_ascii() && !text.contains('\r');
    if !ascii {
        places.reserve(text.chars().count() + 1);
        let mut i = 0;
        while i < text.len() {
            places.push(i);
            i = cluster_end(text, i);
        }
        places.push(text.len());
    }
    let count = if ascii { text.len() } else { places.len() - 1 };
    let pos = |i: usize| if ascii { i } else { places[i] };
    let first = |i: usize| if ascii { text.as_bytes()[i] as char } else { text[pos(i)..].chars().next().unwrap() };
    let single = |i: usize| {
        let c = first(i);
        let rest = if ascii { "" } else { &text[pos(i) + c.len_utf8()..pos(i + 1)] };
        if rest.is_empty() || line(c) || matches!(c, '‼' | '⁉') && rest == "\u{fe0f}" { c } else { '\0' }
    };
    let mut out = Vec::new();
    let mut start = 0;
    let mut token_end = 0;
    let mut in_address = false;
    let mut i = 0;
    while i < count && first(i).is_whitespace() {
        i += 1;
    }
    if i == count {
        return out;
    }
    while i < count {
        let at = i;
        let c = single(i);
        i += 1;
        if !line(c) {
            if !mark(c) {
                continue;
            }
            if c == '｡' && at > 0 && i < count && !first(i).is_whitespace() {
                let before = first(at - 1);
                if !matches!(Script::of(before), Some(Script::Han | Script::Kana)) && !('ｦ'..='ﾟ').contains(&before)
                {
                    continue;
                }
            }
            while i < count {
                let next = single(i);
                if !mark(next) && !closing(next) {
                    break;
                }
                i += 1;
            }
            if spaced(c) {
                let mut after = i;
                while after < count && (emoji(first(after)) || closing(single(after))) {
                    after += 1;
                }
                if after == count || first(after).is_whitespace() {
                    i = after;
                }
            }
        }
        let end = i;
        let mut newline = false;
        while i < count && first(i).is_whitespace() {
            newline |= line(first(i));
            i += 1;
        }
        if spaced(c) && i < count && !newline {
            if end == i {
                if at == 0 || !exclaims(c) || !changes(first(at - 1), first(i)) {
                    continue;
                }
                if at >= token_end {
                    let mut begin = at;
                    while begin > 0 && !first(begin - 1).is_whitespace() {
                        begin -= 1;
                    }
                    token_end = i;
                    while token_end < count && !first(token_end).is_whitespace() {
                        token_end += 1;
                    }
                    in_address = address(&text[pos(begin)..pos(token_end)]);
                }
                if in_address {
                    continue;
                }
            } else if (period(c) || c == '…')
                && has_case(&text[pos(i)..pos(i + 1)], LOWER)
                && (at == 0 || !changes(first(at - 1), first(i)))
                || period(c)
                    && at > 0
                    && has_case(&text[pos(at - 1)..pos(at)], UPPER)
                    && (at == 1 || flags(first(at - 2)) & ALPHABETIC == 0)
            {
                continue;
            }
        }
        out.push(start..pos(i));
        start = pos(i);
    }
    if start < text.len() {
        out.push(start..text.len());
    }
    out
}
