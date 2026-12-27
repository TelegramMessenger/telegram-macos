use crate::letters::LETTERS;
use crate::names::range_of;
use telegram_characters::combining_class;

const NON_JOINER: char = '\u{200C}';
const JOINER: char = '\u{200D}';
const VIRAMA: u8 = 9;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Direction {
    Left,
    LeftMark,
    Right,
    ArabicDigit,
    Digit,
    Neutral,
    Mark,
    Space,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Joining {
    Alone,
    Before,
    After,
    Both,
    Through,
}

#[derive(Clone, Copy)]
pub(crate) struct Letter {
    direction: Direction,
    joining: Joining,
}

impl Letter {
    pub(crate) fn of(character: char) -> Option<Self> {
        let (direction, joining) = match character {
            'a'..='z' | 'A'..='Z' => (Direction::Left, Joining::Alone),
            '0'..='9' => (Direction::Digit, Joining::Alone),
            '\0'..=' ' => (Direction::Space, Joining::Alone),
            '!'..='\x7F' | NON_JOINER | JOINER => (Direction::Neutral, Joining::Alone),
            _ => {
                let (letter, _) = range_of(&LETTERS, character, |&(first, last, ..)| (first, last))?;
                (letter.2, letter.3)
            }
        };
        Some(Self { direction, joining })
    }
}

pub(crate) struct Directions {
    pub(crate) is_right_to_left: bool,
    pub(crate) are_valid: bool,
}

fn directions(letters: &[Letter]) -> Directions {
    use Direction::*;
    let has = |direction| letters.iter().any(|letter| letter.direction == direction);
    let first = letters.first().map_or(Neutral, |letter| letter.direction);
    let last =
        letters.iter().rev().map(|letter| letter.direction).find(|&direction| direction != Mark).unwrap_or(first);
    let has_left = has(Left) || has(LeftMark);
    let has_right = has(Right) || has(ArabicDigit);
    let are_valid = match first {
        Left => matches!(last, Left | LeftMark | Digit) && !has_right,
        Right => matches!(last, Right | Digit | ArabicDigit) && !has_left && !(has(Digit) && has(ArabicDigit)),
        _ => false,
    };
    Directions { is_right_to_left: has_right, are_valid: are_valid && !has(Space) }
}

fn joins(label: &str, place: usize, letters: &[Letter]) -> bool {
    let (before, after) = letters.split_at(place);
    let is_through = |letter: &&Letter| letter.joining != Joining::Through;
    let left = before.iter().rev().find(is_through);
    let right = after[1..].iter().find(is_through);
    let follows_a_virama =
        place > 0 && label.chars().nth(place - 1).is_some_and(|sign| combining_class(sign) == VIRAMA);
    follows_a_virama
        || label.chars().nth(place) == Some(NON_JOINER)
            && left.is_some_and(|letter| matches!(letter.joining, Joining::After | Joining::Both))
            && right.is_some_and(|letter| matches!(letter.joining, Joining::Before | Joining::Both))
}

pub(crate) fn checked(label: &str) -> Option<Directions> {
    let letters = label.chars().map(Letter::of).collect::<Option<Vec<_>>>()?;
    let starts_with_a_mark = matches!(letters.first()?.direction, Direction::Mark | Direction::LeftMark);
    let third_and_fourth = label.encode_utf16().skip(2).take(2);
    let has_wrong_hyphens =
        label.starts_with('-') || label.ends_with('-') || third_and_fourth.eq([b'-'.into(), b'-'.into()]);
    let mut joiners = label.chars().enumerate().filter(|(_, sign)| matches!(*sign, NON_JOINER | JOINER));
    let is_valid = !starts_with_a_mark && !has_wrong_hyphens && joiners.all(|(place, _)| joins(label, place, &letters));
    is_valid.then(|| directions(&letters))
}
