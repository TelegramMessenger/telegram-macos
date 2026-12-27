use std::collections::HashSet;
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
