use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_document_records::{
    cards, crop_reply, is_plain_link, is_safe_link,
    limits::{CONTACT_BYTES, CONTACT_CARDS, CONTACT_FIELDS, CONTACT_FIELDS_OF_A_KIND},
};

fn put_u32(out: &mut Vec<u8>, value: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

fn put_slice(out: &mut Vec<u8>, text: &[u8]) -> Option<()> {
    put_u32(out, text.len())?;
    out.extend_from_slice(text);
    Some(())
}

fn put_option_u32(out: &mut Vec<u8>, value: Option<u32>) {
    match value {
        Some(value) => {
            out.push(1);
            out.extend_from_slice(&value.to_le_bytes());
        }
        None => {
            out.push(0);
            out.extend_from_slice(&[0; 4]);
        }
    }
}

pub fn contact_cards(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > CONTACT_BYTES {
            return None;
        }
        let parsed = cards(input)?;
        let contact = parsed.first()?;
        if parsed.len() > CONTACT_CARDS || contact.fields.len() > CONTACT_FIELDS
            || contact.fields.chunk_by(|a, b| a.kind == b.kind).any(|group| group.len() > CONTACT_FIELDS_OF_A_KIND)
        {
            return None;
        }
        let mut out = Vec::new();
        put_u32(&mut out, parsed.len())?;
        for part in [
            contact.given_name.as_bytes(),
            contact.family_name.as_bytes(),
            contact.middle_name.as_bytes(),
            contact.name_prefix.as_bytes(),
            contact.name_suffix.as_bytes(),
            contact.organization.as_bytes(),
            contact.job_title.as_bytes(),
        ] {
            put_slice(&mut out, part)?;
        }
        match contact.birthday {
            Some(birthday) => {
                out.push(1);
                put_option_u32(&mut out, birthday.era);
                put_option_u32(&mut out, birthday.year);
                put_option_u32(&mut out, birthday.month);
                put_option_u32(&mut out, birthday.day);
            }
            None => out.push(0),
        }
        put_u32(&mut out, contact.fields.len())?;
        for field in &contact.fields {
            out.push(field.kind as u8);
            match &field.label {
                Some(label) => {
                    out.push(1);
                    put_slice(&mut out, label.as_bytes())?;
                }
                None => out.push(0),
            }
            put_slice(&mut out, field.value.as_bytes())?;
            put_slice(&mut out, field.identifier.as_bytes())?;
        }
        Some(out)
    })
}

pub fn units(limits: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((count, marks)) = output.split_at_mut_checked(4) else { return false };
    let Ok(maximum) = usize::try_from(limits >> 1) else { return false };
    let Some(length) = telegram_document_records::utf16_marks(input, maximum, limits & 1 != 0, marks) else {
        return false;
    };
    count.copy_from_slice(&length.to_le_bytes());
    true
}

pub fn safe_link(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    std::str::from_utf8(input).is_ok_and(is_safe_link)
}

pub fn plain_link(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    is_plain_link(input)
}

pub fn crop_subject(packed: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let width = (packed & 0xFFFF) as u32;
        let height = ((packed >> 16) & 0xFFFF) as u32;
        let bytes_per_row = usize::try_from(packed >> 32).ok()?;
        crop_reply(input, width, height, bytes_per_row)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    #[test]
    fn spaced_card_boundaries_count_both_cards_but_return_only_the_first() {
        let card = b"BEGIN:VCARD \r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\t \r\n";
        let single = answer_bytes(contact_cards(0, card)).unwrap();
        let pair = answer_bytes(contact_cards(0, &card.repeat(2))).unwrap();
        assert_eq!(&pair[..4], &2u32.to_le_bytes());
        assert_eq!(&pair[4..], &single[4..]);
    }

    #[test]
    fn limits_and_operations_work() {
        let oversized = vec![b'a'; CONTACT_BYTES + 1];
        assert!(answer_bytes(contact_cards(0, &oversized)).is_none());
        let card = b"BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\r\n";
        let packed = answer_bytes(contact_cards(0, card)).unwrap();
        assert_eq!(&packed[..4], &1u32.to_le_bytes());
        assert!(safe_link(0, b"https://example.org", &mut []));
        assert!(!safe_link(0, b"javascript:alert(1)", &mut []));
        assert!(plain_link(0, b"https://example.org/a", &mut []));
        assert!(!plain_link(0, b"https://example.org/a b", &mut []));
        let bgra = [10u8, 20, 30, 255];
        let header = 1u64 | (1u64 << 16) | (4u64 << 32);
        let cropped = answer_bytes(crop_subject(header, &bgra)).unwrap();
        assert_eq!(&cropped[40..], &[30, 20, 10, 255]);
        assert!(answer_bytes(crop_subject(0, &bgra)).is_none());
    }
}
