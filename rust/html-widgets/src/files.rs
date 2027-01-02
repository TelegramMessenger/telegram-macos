use std::collections::HashSet;
use std::io::{self, Read};
use std::path::Path;
pub const MAXIMUM_SIZE: usize = 256 * 1024;
#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
pub struct Message {
    pub peer: i64,
    pub namespace: i32,
    pub id: i32,
}

impl Message {
    pub fn parse(name: &str) -> Option<Self> {
        let mut parts = name.strip_suffix(".json")?.split('_').filter(|s| !s.is_empty());
        let message = Self {
            peer: parts.next()?.parse().ok()?,
            namespace: parts.next()?.parse().ok()?,
            id: parts.next()?.parse().ok()?,
        };
        parts.next().is_none().then_some(message)
    }

    pub fn name(self) -> String {
        format!("{}_{}_{}.json", self.peer, self.namespace, self.id)
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Hash)]
pub struct Key<B> {
    pub base: B,
    pub account: i64,
    pub message: Message,
    pub profile: bool,
}

impl<B> Key<B> {
    pub fn path(&self, base_path: &str) -> String {
        let name = if self.profile { format!("{}_profile.json", self.message.peer) } else { self.message.name() };
        format!("{base_path}/widget-storage/{name}")
    }
}

pub enum Removal<'a> {
    All,
    Peer(i64),
    Messages(&'a HashSet<Message>),
}

impl Removal<'_> {
    pub fn covers(&self, message: Message) -> bool {
        match self {
            Self::All => true,
            Self::Peer(peer) => *peer == message.peer,
            Self::Messages(set) => set.contains(&message),
        }
    }

    pub fn removes_file(&self, name: &str) -> Result<bool, crate::Fallback> {
        Ok(match self {
            Self::All => true,
            Self::Peer(peer) => crate::ascii(name)?.starts_with(&format!("{peer}_")),
            Self::Messages(set) => Message::parse(name).is_some_and(|m| set.contains(&m) && m.name() == name),
        })
    }
}

pub enum Write {
    Remove,
    Skip,
    Save,
}

pub fn write(empty: bool, base_exists: bool) -> Write {
    if empty {
        Write::Remove
    } else if base_exists {
        Write::Save
    } else {
        Write::Skip
    }
}

fn directory(base: &str) -> String {
    format!("{base}/widget-storage")
}

fn names(base: &str) -> Vec<String> {
    let entries = std::fs::read_dir(directory(base)).into_iter().flatten();
    entries.filter_map(|entry| entry.ok()?.file_name().into_string().ok()).collect()
}

fn delete(path: &str) {
    let Ok(found) = std::fs::symlink_metadata(path) else { return };
    let _ = if found.is_dir() { std::fs::remove_dir_all(path) } else { std::fs::remove_file(path) };
}

pub fn messages(base: &str) -> Vec<Message> {
    names(base).iter().filter_map(|name| Message::parse(name)).collect()
}

pub fn remove(removal: &Removal, base: &str) {
    let directory = directory(base);
    match removal {
        Removal::All => delete(&directory),
        Removal::Peer(peer) => {
            let prefix = format!("{peer}_");
            for name in names(base).into_iter().filter(|name| name.starts_with(&prefix)) {
                delete(&format!("{directory}/{name}"));
            }
        }
        Removal::Messages(messages) => {
            for message in messages.iter() {
                delete(&format!("{directory}/{}", message.name()));
            }
        }
    }
}

pub fn read(path: &str) -> Option<Vec<u8>> {
    let found = std::fs::metadata(path).ok()?;
    if !found.is_file() || found.len() > MAXIMUM_SIZE as u64 {
        return None;
    }
    let mut bytes = Vec::new();
    std::fs::File::open(path).ok()?.take(MAXIMUM_SIZE as u64 + 1).read_to_end(&mut bytes).ok()?;
    (bytes.len() <= MAXIMUM_SIZE).then_some(bytes)
}

fn replace(path: &str, bytes: &[u8]) -> io::Result<()> {
    if let Some(parent) = Path::new(path).parent() {
        std::fs::create_dir_all(parent)?;
    }
    let next = format!("{path}.{}.tmp", std::process::id());
    let saved = std::fs::write(&next, bytes).and_then(|()| std::fs::rename(&next, path));
    if saved.is_err() {
        let _ = std::fs::remove_file(&next);
    }
    saved
}

pub fn save(key: &Key<String>, values: &[u8]) {
    let path = key.path(&key.base);
    match write(values.is_empty(), Path::new(&key.base).exists()) {
        Write::Remove => delete(&path),
        Write::Skip => {}
        Write::Save => {
            let _ = replace(&path, values);
        }
    }
}
