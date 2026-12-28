use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_installed_fonts::{Catalog, Face};

fn word(input: &mut &[u8]) -> Option<usize> {
    let (value, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    Some(u32::from_le_bytes(*value) as usize)
}

fn strings<'a>(input: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = word(input)?;
    if count > input.len() / 4 {
        return None;
    }
    (0..count)
        .map(|_| {
            let len = word(input)?;
            let (part, rest) = input.split_at_checked(len)?;
            *input = rest;
            std::str::from_utf8(part).ok()
        })
        .collect()
}

fn open(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |catalog: &Catalog<'static>| catalog.emoji_indices().len(),
        || {
            if id != 0 {
                return None;
            }
            let count = word(&mut input)?;
            if count > input.len() / 12 {
                return None;
            }
            let records = (0..count)
                .map(|_| {
                    Some((
                        strings(&mut input)?,
                        match word(&mut input)? {
                            0 => false,
                            1 => true,
                            _ => return None,
                        },
                        strings(&mut input)?,
                    ))
                })
                .collect::<Option<Vec<_>>>()?;
            let order = strings(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let faces: Vec<_> = records
                .iter()
                .map(|(families, styled, post_script)| Face {
                    families,
                    styles: if *styled { &["Bold"] } else { &[] },
                    post_script,
                    true_type: false,
                    has_outlines: false,
                })
                .collect();
            Some(
                Catalog::with_emoji_order(&faces, Some(&order))
                    .ok()?
                    .into_owned(),
            )
        },
    )
}

fn named(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(name) = std::str::from_utf8(input) else {
        return false;
    };
    let Some(catalog) = find::<Catalog<'static>>(id) else {
        return false;
    };
    let Ok(output) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    *output = catalog
        .named(name)
        .map_or(u64::MAX, |index| index as u64)
        .to_le_bytes();
    true
}

fn emoji(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(catalog) = find::<Catalog<'static>>(id) else {
        return false;
    };
    let (out, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if !input.is_empty() || out.len() != catalog.emoji_indices().len() {
        return false;
    }
    for (out, &index) in out.iter_mut().zip(catalog.emoji_indices()) {
        *out = (index as u64).to_le_bytes();
    }
    true
}

loom_bridge::border! { answer telegram_installed_fonts_open = open; }
loom_bridge::border! { fill telegram_installed_fonts_named = named; fill telegram_installed_fonts_emoji = emoji; }
