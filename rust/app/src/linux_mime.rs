use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_linux_mime::{Database, Directory};

loom_bridge::border! {
    answer telegram_mime_load = load;
    answer telegram_mime_of_name = of_name;
    answer telegram_mime_of_extension = of_extension;
    answer telegram_mime_icon_names = icon_names;
    answer telegram_mime_extension = extension;
}

fn file<'a>(rest: &mut &'a [u8]) -> Option<&'a [u8]> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    let (data, tail) = tail.split_at_checked(usize::try_from(u32::from_le_bytes(*head)).ok()?)?;
    *rest = tail;
    Some(data)
}

fn database(mut input: &[u8]) -> Option<Database> {
    let mut directories = Vec::new();
    while input != [0] {
        directories.push(Directory {
            aliases: file(&mut input)?,
            icons: file(&mut input)?,
            subclasses: file(&mut input)?,
            generic_icons: file(&mut input)?,
            globs: file(&mut input)?,
        });
    }
    Database::load(&directories)
}

fn load(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || database(input))
}

fn answer(
    id: u64,
    input: &[u8],
    question: impl FnOnce(&Database, &str) -> Option<String>,
) -> LoomBridgeAnswer {
    bytes(|| {
        let database = find::<Database>(id)?;
        question(&database, std::str::from_utf8(input).ok()?).map(String::into_bytes)
    })
}

fn of_name(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(id, input, |db, name| db.mime_type(name).map(str::to_owned))
}

fn of_extension(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(id, input, |db, extension| {
        db.mime_type_for_extension(extension).map(str::to_owned)
    })
}

fn icon_names(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(id, input, |db, mime| Some(db.icon_names(mime).join("\n")))
}

fn extension(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(id, input, |db, mime| {
        db.filename_extension(mime).map(str::to_owned)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn database_reads_files_and_refuses_broken_input() {
        let mut input = Vec::new();
        for file in ["", "", "", "", "50:text/plain:*.txt\n"] {
            input.extend_from_slice(&u32::try_from(file.len()).unwrap().to_le_bytes());
            input.extend_from_slice(file.as_bytes());
        }
        input.push(0);
        let found = database(&input).unwrap();
        assert_eq!(found.mime_type_for_extension("txt"), Some("text/plain"));
        assert!(database(&input[..input.len() - 1]).is_none());
        assert!(database(&[1, 0]).is_none());
        assert!(database(&[0]).is_some());
    }
}
