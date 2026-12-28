use crate::{Enclosure, Error, Item, Output, read};
use telegram_characters::is_same;

pub fn encode(items: &[Item<'_>]) -> Option<Vec<u8>> {
    let mut bytes = Vec::new();
    length(&mut bytes, items.len()).ok()?;
    for item in items {
        group(
            &mut bytes,
            &item.notes,
            &item.minimum_system,
            item.enclosures.len(),
        )
        .ok()?;
        for fields in &item.enclosures {
            enclosure(&mut bytes, fields).ok()?;
        }
    }
    Some(bytes)
}

pub fn encode_feed(input: &[u8]) -> Result<Vec<u8>, Error> {
    let mut output = Wire {
        bytes: vec![0; 4],
        pending: Vec::new(),
        groups: 0,
        enclosures: 0,
    };
    read(input, &mut output)?;
    output.bytes[..4].copy_from_slice(&output.groups.to_le_bytes());
    Ok(output.bytes)
}

const REQUIRED: [&str; 5] = [
    "sparkle:version",
    "sparkle:os",
    "url",
    "length",
    "sparkle:edSignature",
];
const OPTIONAL: [&str; 3] = ["forbidden", "sparkle:shortVersionString", "critical"];

struct Wire {
    bytes: Vec<u8>,
    pending: Vec<u8>,
    groups: u32,
    enclosures: usize,
}

impl<'a> Output<'a> for Wire {
    fn want(key: &str) -> bool {
        REQUIRED
            .iter()
            .chain(&OPTIONAL)
            .any(|field| is_same(field, key))
    }

    fn enclosure(&mut self, fields: Enclosure<'a>) -> Result<(), Error> {
        if fields.len() >= REQUIRED.len()
            && REQUIRED
                .iter()
                .all(|required| fields.iter().any(|(key, _)| is_same(key, required)))
        {
            enclosure(&mut self.pending, &fields)?;
            self.enclosures += 1;
        }
        Ok(())
    }

    fn item(&mut self, notes: &mut String, minimum_system: &mut String) -> Result<(), Error> {
        if self.enclosures > 0 {
            self.groups = self.groups.checked_add(1).ok_or(Error::OutputTooLarge)?;
            group(&mut self.bytes, notes, minimum_system, self.enclosures)?;
            self.bytes.append(&mut self.pending);
            self.enclosures = 0;
        }
        Ok(())
    }
}

fn group(
    bytes: &mut Vec<u8>,
    notes: &str,
    minimum_system: &str,
    count: usize,
) -> Result<(), Error> {
    string(bytes, notes)?;
    string(bytes, minimum_system)?;
    length(bytes, count)
}

fn enclosure(bytes: &mut Vec<u8>, fields: &Enclosure<'_>) -> Result<(), Error> {
    length(bytes, fields.len())?;
    for (key, value) in fields {
        string(bytes, key)?;
        string(bytes, value)?;
    }
    Ok(())
}

fn length(bytes: &mut Vec<u8>, value: usize) -> Result<(), Error> {
    bytes.extend_from_slice(
        &u32::try_from(value)
            .map_err(|_| Error::OutputTooLarge)?
            .to_le_bytes(),
    );
    Ok(())
}

fn string(bytes: &mut Vec<u8>, value: &str) -> Result<(), Error> {
    length(bytes, value.len())?;
    bytes.extend_from_slice(value.as_bytes());
    Ok(())
}
