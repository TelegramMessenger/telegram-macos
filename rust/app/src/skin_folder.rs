use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_skin_folder::{Files, Versions, pack, split};

pub fn packed(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut input = input;
        let mut versions = Versions::new();
        for _ in 0..number(&mut input)? {
            let name = text(&mut input)?;
            versions.insert(name, text(&mut input)?.parse().ok()?);
        }
        let files = files(input)?;
        Some(match pack(&files, &versions) {
            Ok(package) => answer(0, package.as_bytes()),
            Err(failure) => answer(1, failure.as_bytes()),
        })
    })
}

pub fn parts(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut input = input;
        let mut versions = Versions::new();
        for _ in 0..number(&mut input)? {
            let name = text(&mut input)?;
            versions.insert(name, text(&mut input)?.parse().ok()?);
        }
        let Ok(package) = std::str::from_utf8(input) else {
            return Some(answer(1, b"Supply a source-only .tgskin object."));
        };
        match split(package, &versions) {
            Ok(files) => {
                let mut output = answer(0, &[]);
                for (path, content) in &files {
                    for field in [path, content] {
                        output.extend_from_slice(&u32::try_from(field.len()).ok()?.to_le_bytes());
                        output.extend_from_slice(field.as_bytes());
                    }
                }
                Some(output)
            }
            Err(failure) => Some(answer(1, failure.as_bytes())),
        }
    })
}

fn answer(state: u8, body: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(body.len() + 1);
    output.push(state);
    output.extend_from_slice(body);
    output
}

fn number(input: &mut &[u8]) -> Option<usize> {
    let (head, tail) = input.split_first_chunk::<4>()?;
    *input = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn text(input: &mut &[u8]) -> Option<String> {
    let length = number(input)?;
    let (head, tail) = input.split_at_checked(length)?;
    *input = tail;
    std::str::from_utf8(head).ok().map(str::to_owned)
}

fn files(mut input: &[u8]) -> Option<Files> {
    let mut files = Files::new();
    while !input.is_empty() {
        let path = text(&mut input)?;
        files.insert(path, text(&mut input)?);
    }
    Some(files)
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn result(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some(find::<Vec<u8>>(id)?.as_ref().clone())
    }

    fn fields(values: &[&str]) -> Vec<u8> {
        let mut output = Vec::new();
        for value in values {
            output.extend_from_slice(&(value.len() as u32).to_le_bytes());
            output.extend_from_slice(value.as_bytes());
        }
        output
    }

    #[test]
    fn folders_pack_and_split_and_wrong_sizes_are_refused() {
        let mut input = 0u32.to_le_bytes().to_vec();
        input.extend(fields(&["manifest.json", "{\"id\":\"a\"}"]));
        let package = result(packed(0, &input)).unwrap();
        assert_eq!(package, b"\0{\"manifest\":{\"id\":\"a\"}}");
        let mut back = 0u32.to_le_bytes().to_vec();
        back.extend_from_slice(&package[1..]);
        let mut expected = vec![0];
        expected.extend(fields(&["manifest.json", "{\"id\": \"a\"}\n"]));
        assert_eq!(result(parts(0, &back)).unwrap(), expected);
        assert_eq!(
            result(packed(0, &0u32.to_le_bytes())).unwrap(),
            b"\x01Add manifest.json."
        );
        assert!(result(packed(0, &input[..input.len() - 1])).is_none());
        assert!(result(packed(0, &u32::MAX.to_le_bytes())).is_none());
        assert!(result(parts(0, &[1, 0])).is_none());
    }
}
