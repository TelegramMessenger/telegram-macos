use crate::signs::{is_alone, split_once, trimmed};
use std::borrow::Cow;
use telegram_characters::cluster_end;

const FIRST_IDEOGRAPH: char = '\u{2E80}';

fn words(text: &str) -> Vec<&str> {
    let (mut words, mut start, mut at) = (Vec::new(), 0, 0);
    while at < text.len() {
        let end = cluster_end(text, at);
        if text[at..].starts_with(char::is_whitespace) {
            words.push(&text[start..at]);
            start = end;
        }
        at = end;
    }
    words.push(&text[start..]);
    words.retain(|word| !word.is_empty());
    words
}

fn is_a_title(word: &str) -> bool {
    word.ends_with('.') && is_alone(word, word.len() - 1..word.len())
}

pub(crate) fn from_formatted(text: &str) -> [Cow<'_, str>; 4] {
    let text = trimmed(text);
    let mut names = [const { Cow::Borrowed("") }; 4];
    let [prefix, given, middle, family] = &mut names;
    if let Some((before, after)) = split_once(text, b',') {
        (*family, *given) = (trimmed(before).into(), trimmed(after).into());
        return names;
    }
    match &*words(text) {
        [] => {}
        [word] if word.chars().all(|character| character >= FIRST_IDEOGRAPH) => {
            let (first, rest) = word.split_at(cluster_end(word, 0));
            (*family, *given) = (first.into(), rest.into());
        }
        [word] => *given = (*word).into(),
        words => {
            let title = words.first().filter(|word| is_a_title(word));
            let words = &words[usize::from(title.is_some())..];
            *prefix = title.copied().unwrap_or_default().into();
            *given = words[0].into();
            if let [_, between @ .., last] = words {
                *family = (*last).into();
                *middle = if let [word] = between { (*word).into() } else { between.join(" ").into() };
            }
        }
    }
    names
}
