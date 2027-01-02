#![forbid(unsafe_code)]

use std::collections::{HashMap, hash_map::Entry};
use telegram_characters::canonical;
use telegram_screen_updates::json::Document;
mod queue;
pub use queue::{DownloadQueue, Next};

#[derive(Debug, PartialEq, Eq)]
pub struct Download {
    pub name: String,
    pub ext: String,
    pub sha256: String,
    pub size: i64,
    pub message_id: i32,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Catalog {
    pub channel_id: Option<i64>,
    pub username: String,
    pub downloads: Vec<(String, Download)>,
}

pub fn read(bytes: &[u8]) -> Option<Catalog> {
    let source = str::from_utf8(bytes).ok()?;
    let source = source.strip_prefix('\u{feff}').unwrap_or(source);
    if source.contains('\0')
        || source.contains('\u{feff}')
        || source
            .split('\\')
            .skip(1)
            .filter_map(|s| s.strip_prefix('u')?.get(..4))
            .any(|hex| hex.eq_ignore_ascii_case("feff"))
    {
        return None;
    }
    let document = Document::read(source.as_bytes())?;
    let [version, channel, user, entries] = document.root().fields(["version", "channelId", "username", "entries"])?;
    version?.integer()?;
    let id = channel?.integer()?;
    let username = user?.text()?.into_owned();
    let channel_id = (id != 0 && !username.is_empty()).then_some(id);
    let mut downloads: Vec<(String, Download)> = Vec::new();
    let mut positions = HashMap::<String, usize>::new();
    for entry in entries?.items()? {
        let [name, ext, hash, size, remote, message] =
            entry.fields(["name", "ext", "sha256", "size", "remote", "messageId"])?;
        let name = name?.text()?;
        let ext = match ext {
            Some(value) if !value.is_null() => value.text()?,
            _ => "tgs".into(),
        };
        let sha256 = hash?.text()?;
        let size = size?.integer()?;
        let remote = remote?.flag()?;
        let message_id = i32::try_from(message?.integer()?).ok()?;
        if channel_id.is_none()
            || !remote
            || message_id <= 0
            || !(1..=2 * 1024 * 1024).contains(&size)
            || sha256.len() != 64
            || !sha256.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
            || !(1..=8).contains(&ext.len())
            || !ext.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
        {
            continue;
        }
        let key = format!("{name}.{ext}");
        let download =
            Download { name: name.into_owned(), ext: ext.into_owned(), sha256: sha256.into_owned(), size, message_id };
        match positions.entry(canonical(&key).into_owned()) {
            Entry::Occupied(old) => downloads[*old.get()].1 = download,
            Entry::Vacant(slot) => {
                slot.insert(downloads.len());
                downloads.push((key, download));
            }
        }
    }
    Some(Catalog { channel_id, username, downloads })
}
