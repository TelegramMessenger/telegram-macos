use std::ops::Range;

type Groups = Vec<Range<usize>>;

pub(crate) struct Found {
    pub(crate) end: usize,
    pub(crate) groups: Groups,
}

pub(crate) fn at_start(pattern: &str, number: &str) -> Option<Found> {
    find(pattern, number, false)
}

pub(crate) fn whole(pattern: &str, number: &str) -> Option<Found> {
    find(pattern, number, true)
}

fn find(pattern: &str, number: &str, is_whole: bool) -> Option<Found> {
    let mut found = Found { end: 0, groups: Vec::new() };
    let mut finish = |_: &mut Groups, place: usize| {
        found.end = place;
        !is_whole || place == number.len()
    };
    branches(pattern.as_bytes(), number.as_bytes(), 0, &mut found.groups, &mut finish).then_some(found)
}

type Next<'a> = &'a mut dyn FnMut(&mut Groups, usize) -> bool;

fn branches(pattern: &[u8], number: &[u8], place: usize, groups: &mut Groups, next: Next) -> bool {
    let mut depth = 0;
    let is_end = |&byte: &u8| {
        depth += i32::from(byte == b'(') - i32::from(byte == b')');
        depth == 0 && byte == b'|'
    };
    pattern.split(is_end).any(|branch| steps(branch, number, place, groups, next))
}

fn steps(pattern: &[u8], number: &[u8], place: usize, groups: &mut Groups, next: Next) -> bool {
    let length = match pattern {
        [] => return next(groups, place),
        [b'$', rest @ ..] => return place == number.len() && steps(rest, number, place, groups, next),
        [b'(', rest @ ..] => return group(rest, number, place, groups, next),
        [b'[', rest @ ..] => 2 + rest.iter().take_while(|&&byte| byte != b']').count(),
        [b'\\', ..] => 2,
        _ => 1,
    };
    let (digits, rest) = pattern.split_at(length);
    let (least, most, rest) = quantifier(rest);
    let fitting = number[place..].iter().take(most).take_while(|&&digit| has(digits, digit)).count();
    (least..=fitting).rev().any(|count| steps(rest, number, place + count, groups, next))
}

fn group(pattern: &[u8], number: &[u8], place: usize, groups: &mut Groups, next: Next) -> bool {
    let mut depth = 1;
    let is_inside = |&&byte: &&u8| {
        depth += i32::from(byte == b'(') - i32::from(byte == b')');
        depth > 0
    };
    let (inside, rest) = pattern.split_at(pattern.iter().take_while(is_inside).count());
    let (least, _, rest) = quantifier(&rest[1..]);
    let is_found = match inside {
        [b'?', b'=', ahead @ ..] => {
            return branches(ahead, number, place, groups, &mut |_, _| true)
                && steps(rest, number, place, groups, next);
        }
        [b'?', b':', inside @ ..] => {
            branches(inside, number, place, groups, &mut |groups, end| steps(rest, number, end, groups, next))
        }
        _ => branches(inside, number, place, groups, &mut |groups, end| {
            groups.push(place..end);
            let is_found = steps(rest, number, end, groups, next);
            if !is_found {
                groups.pop();
            }
            is_found
        }),
    };
    is_found || (least == 0 && steps(rest, number, place, groups, next))
}

fn has(digits: &[u8], digit: u8) -> bool {
    match digits {
        [b'[', rest @ ..] => has(rest, digit),
        [b'\\', ..] => true,
        [first, b'-', last, rest @ ..] => (first..=last).contains(&&digit) || has(rest, digit),
        [first, rest @ ..] => *first == digit || has(rest, digit),
        [] => false,
    }
}

fn quantifier(pattern: &[u8]) -> (usize, usize, &[u8]) {
    match pattern {
        [b'?', rest @ ..] => (0, 1, rest),
        [b'*', rest @ ..] => (0, usize::MAX, rest),
        [b'{', rest @ ..] => {
            let mut parts = rest.splitn(2, |&byte| byte == b'}');
            let mut bounds = parts.next().unwrap_or_default().split(|&byte| byte == b',').map(count);
            let least = bounds.next().unwrap_or_default();
            (least, bounds.next().unwrap_or(least), parts.next().unwrap_or_default())
        }
        _ => (1, 1, pattern),
    }
}

fn count(digits: &[u8]) -> usize {
    digits.iter().fold(0, |count, digit| count * 10 + usize::from(digit - b'0'))
}
