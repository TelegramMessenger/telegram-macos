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
    spaced(c) || (!c.is_ascii() && "。｡！？؟۔।॥։።፧။។៕།‽⸮᙮᠃᠉܀܁܂߹᥄᥅᭞᭟꧈꧉᱾᱿꘎꘏꓿꩝꩞꩟꯫﹒﹖﹗︒︕︖𑅁𑅂𑅃፨⸼꛳꛷꡶꡷꣎꣏꤯꫰꫱".contains(c))
}
fn closing(c: char) -> bool {
    "\"')]}»”’」』）“‘«›‹》〉】〕〗〙〛〞〟］｝｣﹂﹄﹚﹜﹞｠⟩⟧⟫﴾༽༻᚜⁆⁾₎⌉⌋\u{232a}⟆⟭⟯⦄⦆⦈⦊⦌⦎⦐⦒⦔⦖⦘⧙⧛⧽⸃⸅⸊⸍⸝⸡⸣⸥⸧⸩⹖⹘⹚⹜︘︶︸︺︼︾﹀﹈".contains(c)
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
                if !matches!(Script::of(before), Some(Script::Han | Script::Kana)) && !('ｦ'..='ﾟ').contains(&before) {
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
