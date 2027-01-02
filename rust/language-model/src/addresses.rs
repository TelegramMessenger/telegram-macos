use crate::words::word_part;

fn name(b: u8) -> bool {
    b.is_ascii_lowercase() || b.is_ascii_digit()
}
fn end(bytes: &[u8], start: usize, test: impl Fn(u8) -> bool) -> usize {
    start + bytes[start..].iter().take_while(|&&b| test(b)).count()
}

fn last_domain(bytes: &[u8], mut at: usize) -> (usize, usize, usize) {
    let (mut dot, mut stop) = (at, at);
    loop {
        let next = end(bytes, at, |b| name(b) || b == b'-');
        if next == at || bytes.get(next) != Some(&b'.') {
            return (dot, stop, next);
        }
        at = next + 1;
        let limit = end(bytes, at, |b| b.is_ascii_lowercase());
        if limit > at + 1 && !part(bytes, limit) {
            dot = next;
            stop = limit;
        }
    }
}

fn part(bytes: &[u8], at: usize) -> bool {
    bytes.get(at).is_some_and(|&b| name(b) || b == b'_')
}

pub(crate) fn may_contain_address(raw: &str) -> bool {
    let bytes = raw.as_bytes();
    let len = bytes.len();
    if !bytes.iter().any(|&b| matches!(b, b'@' | b'#' | b'/' | b'$' | b'.' | b':')) {
        return false;
    }
    let mut i = 0;
    while i < len {
        let b = bytes[i];
        if !b.is_ascii_graphic() {
            i += 1;
            continue;
        }
        let start = i;
        while i < len && bytes[i].is_ascii_graphic() {
            i += 1;
        }
        let run = &bytes[start..i];
        if run.len() < 2 {
            continue;
        }
        if matches!(run[0], b'#' | b'/' | b'$') && (run[1].is_ascii_alphanumeric() || run[1] == b'_') {
            return true;
        }
        if run[..run.len() - 1].contains(&b'@') {
            return true;
        }
        if !run.iter().any(|&x| matches!(x, b'.' | b':')) {
            continue;
        }
        if run.len() >= 4 && run.windows(3).any(|w| w == b"://") {
            return true;
        }
        if run.len() >= 5
            && run.windows(4).any(|w| {
                w[0].to_ascii_lowercase() == b'w'
                    && w[1].to_ascii_lowercase() == b'w'
                    && w[2].to_ascii_lowercase() == b'w'
                    && w[3] == b'.'
            })
        {
            return true;
        }
        for j in 1..run.len().saturating_sub(2) {
            if run[j] == b'.'
                && (run[j - 1].is_ascii_alphanumeric() || run[j - 1] == b'-')
                && run[j + 1].is_ascii_alphabetic()
                && run[j + 2].is_ascii_alphabetic()
            {
                return true;
            }
        }
    }
    false
}

pub(crate) fn remove_bytes(text: &mut [u8]) {
    let mut start = 0;
    while start < text.len() {
        if !text[start].is_ascii_graphic() {
            start += 1;
            continue;
        }
        let mut limit = start + 1;
        while limit < text.len() && text[limit].is_ascii_graphic() {
            limit += 1;
        }
        if text[start..limit - 1].contains(&b'@') {
            text[start..limit].fill(b' ');
        } else if text[start..limit].iter().any(|&b| matches!(b, b'#' | b'/' | b'$' | b'.' | b':')) {
            let run = limit - start;
            let bytes = text[start..limit].to_vec();
            let mut at = 0;
            if matches!(bytes[0], b'#' | b'/' | b'$') {
                let n = end(&bytes[..run], 1, |b| name(b) || b == b'_');
                if n > 1 && !part(&bytes, n) {
                    text[start..start + n].fill(b' ');
                    at = n;
                }
            }
            while at < run {
                let stop = end(&bytes, at, |b| name(b) || matches!(b, b'-' | b'.' | b'+'));
                let scheme = stop + 3 < run && &bytes[stop..stop + 3] == b"://";
                let mut domain = (at, at, at);
                while at < stop {
                    let mut to = at;
                    if scheme && bytes[at].is_ascii_lowercase() {
                        to = run;
                    } else if !matches!(bytes[at], b'.' | b'+') && !(at > 0 && part(&bytes, at - 1)) {
                        if at >= domain.2 {
                            domain = last_domain(&bytes, at);
                        }
                        if at + 4 < run && &bytes[at..at + 4] == b"www." {
                            to = run;
                        } else if at < domain.0 {
                            let mut suffix = domain.1;
                            if bytes.get(suffix) == Some(&b':') && bytes.get(suffix + 1).is_some_and(u8::is_ascii_digit) {
                                suffix = end(&bytes, suffix + 1, |b| b.is_ascii_digit());
                            }
                            to = if matches!(bytes.get(suffix), Some(b'/' | b'?' | b'#')) { run } else { domain.1 };
                        }
                    }
                    if to > at {
                        text[start + at..start + to].fill(b' ');
                    }
                    at = to.max(at + 1);
                }
                if at >= run {
                    break;
                }
                at = stop + 1;
            }
        }
        start = limit + 1;
    }
}

pub(crate) fn remove(text: &mut [char]) {
    let mut bytes = Vec::new();
    let mut start = 0;
    while start < text.len() {
        if !text[start].is_ascii_graphic() {
            start += 1;
            continue;
        }
        let mut limit = start + 1;
        while limit < text.len() && text[limit].is_ascii_graphic() {
            limit += 1;
        }
        if text[start..limit - 1].contains(&'@') {
            text[start..limit].fill(' ');
        } else if text[start..limit].iter().any(|c| matches!(c, '#' | '/' | '$' | '.' | ':')) {
            bytes.clear();
            bytes.extend(text[start..limit].iter().map(|&c| c as u8));
            let left = start > 0 && word_part(text[start - 1]);
            let right = limit < text.len() && word_part(text[limit]);
            if right {
                bytes.push(b'_');
            }
            let run = limit - start;
            let mut at = 0;
            if matches!(bytes[0], b'#' | b'/' | b'$') {
                let n = end(&bytes[..run], 1, |b| name(b) || b == b'_');
                if n > 1 && !part(&bytes, n) {
                    text[start..start + n].fill(' ');
                    at = n;
                }
            }
            while at < run {
                let stop = end(&bytes, at, |b| name(b) || matches!(b, b'-' | b'.' | b'+'));
                let scheme = stop + 3 < run && &bytes[stop..stop + 3] == b"://";
                let mut domain = (at, at, at);
                while at < stop {
                    let mut to = at;
                    if scheme && bytes[at].is_ascii_lowercase() {
                        to = run;
                    } else if !matches!(bytes[at], b'.' | b'+') && !(if at == 0 { left } else { part(&bytes, at - 1) })
                    {
                        if at >= domain.2 {
                            domain = last_domain(&bytes, at);
                        }
                        if at + 4 < run && &bytes[at..at + 4] == b"www." {
                            to = run;
                        } else if at < domain.0 {
                            let mut suffix = domain.1;
                            if bytes.get(suffix) == Some(&b':') && bytes.get(suffix + 1).is_some_and(u8::is_ascii_digit) {
                                suffix = end(&bytes, suffix + 1, |b| b.is_ascii_digit());
                            }
                            to = if matches!(bytes.get(suffix), Some(b'/' | b'?' | b'#')) { run } else { domain.1 };
                        }
                    }
                    if to > at {
                        text[start + at..start + to].fill(' ');
                    }
                    at = to.max(at + 1);
                }
                if at >= run {
                    break;
                }
                at = stop + 1;
            }
        }
        start = limit + 1;
    }
}
