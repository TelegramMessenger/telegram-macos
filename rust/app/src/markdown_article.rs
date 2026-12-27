use loom_bridge::{LoomBridgeAnswer, bytes};
use std::collections::HashSet;
use telegram_markdown_article::{Message, article as read};

fn refused(mut table: &[u8]) -> Option<HashSet<&[u8]>> {
    let mut links = HashSet::new();
    while let Some((length, rest)) = table.split_first_chunk::<4>() {
        let (link, rest) =
            rest.split_at_checked(usize::try_from(u32::from_le_bytes(*length)).ok()?)?;
        links.insert(link);
        table = rest;
    }
    table.is_empty().then_some(links)
}

pub fn article(table: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (table, message) = input.split_at_checked(usize::try_from(table).ok()?)?;
        let refused = refused(table)?;
        let message = Message::read(message)?;
        let page = read(&message, |link| {
            (!refused.contains(link.as_bytes())).then(|| link.into())
        });
        Some(page.map_or_else(Vec::new, |page| page.write(&message)))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer(table: usize, input: &[u8]) -> Option<Vec<u8>> {
        let text = format!("{:?}", article(table as u64, input));
        let id = text
            .split(['{', ':', ','])
            .nth(2)?
            .trim()
            .parse()
            .ok()
            .filter(|_| text.ends_with("state: 0 }"))?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    fn numbers(values: &[u32]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect()
    }

    fn string(text: &str) -> Vec<u8> {
        [&numbers(&[text.len() as u32]), text.as_bytes()].concat()
    }

    fn message(text: &str, link: &str) -> Vec<u8> {
        let run = [
            numbers(&[1, 0, text.len() as u32, 1]),
            string(link),
            numbers(&[1, 1, 0, 0, 0, 0]),
        ]
        .concat();
        let page = [
            b"DOCMARK\x01".to_vec(),
            string(text),
            if text.is_empty() { numbers(&[0]) } else { run },
        ]
        .concat();
        [
            b"DOCMDPR2".to_vec(),
            numbers(&[page.len() as u32]),
            page,
            numbers(&[0]),
        ]
        .concat()
    }

    #[test]
    fn refused_links_become_plain_words() {
        let (link, message) = (
            "https://example.org",
            message("words", "https://example.org"),
        );
        let holds = |bytes: &[u8], text: &str| {
            bytes
                .windows(text.len())
                .any(|part| part == text.as_bytes())
        };
        let whole = answer(0, &message).unwrap();
        assert!(holds(&whole, link) && holds(&whole, "words"));
        let table = string(link);
        let plain = answer(table.len(), &[table.clone(), message.clone()].concat()).unwrap();
        assert!(!holds(&plain, link) && holds(&plain, "words"));
        let other = string("https://example.com");
        assert_eq!(
            answer(other.len(), &[other.clone(), message.clone()].concat()),
            Some(whole)
        );
        for size in [1, 4, table.len() - 1, table.len() + 1, usize::MAX] {
            assert_eq!(
                answer(size, &[table.clone(), message.clone()].concat()),
                None
            );
        }
    }

    #[test]
    fn a_document_without_words_is_not_a_damaged_message() {
        let empty = message("", "");
        assert_eq!(answer(0, &empty), Some(Vec::new()));
        assert_eq!(answer(0, &empty[1..]), None);
        assert_eq!(answer(0, &[]), None);
    }
}
