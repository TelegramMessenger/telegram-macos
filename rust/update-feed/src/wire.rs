use crate::Item;

pub fn encode(items: &[Item<'_>]) -> Option<Vec<u8>> {
    let mut bytes = Vec::new();
    length(&mut bytes, items.len())?;
    for item in items {
        string(&mut bytes, &item.notes)?;
        string(&mut bytes, &item.minimum_system)?;
        length(&mut bytes, item.enclosures.len())?;
        for enclosure in &item.enclosures {
            length(&mut bytes, enclosure.len())?;
            for (key, value) in enclosure {
                string(&mut bytes, key)?;
                string(&mut bytes, value)?;
            }
        }
    }
    Some(bytes)
}

fn length(bytes: &mut Vec<u8>, value: usize) -> Option<()> {
    bytes.extend_from_slice(&u32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

fn string(bytes: &mut Vec<u8>, value: &str) -> Option<()> {
    length(bytes, value.len())?;
    bytes.extend_from_slice(value.as_bytes());
    Some(())
}
