use crate::Refusal;
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::composed;

#[derive(Clone, Copy)]
pub struct Labels<'a> {
    pub hidden: &'a str,
    pub deleted: &'a str,
}

#[derive(Clone, Copy)]
pub enum Name<'a> {
    User { first: Option<&'a str>, last: Option<&'a str>, phone: Option<&'a str>, anonymous: bool },
    Other { title: &'a str, fallback: Option<&'a str> },
}

impl<'a> Name<'a> {
    fn joined((first, last): (&'a str, &'a str)) -> Cow<'a, str> {
        if last.is_empty() { Cow::Borrowed(first) } else { Cow::Owned(format!("{first} {last}")) }
    }

    fn raw_parts(self) -> (&'a str, &'a str) {
        match self {
            Self::User { first, last, .. } => match (first.unwrap_or_default(), last.unwrap_or_default()) {
                ("", name) => (name, ""),
                parts => parts,
            },
            Self::Other { title, .. } => (title, ""),
        }
    }

    pub fn raw(self) -> Cow<'a, str> {
        Self::joined(self.raw_parts())
    }

    fn title_parts(self, labels: Labels<'a>) -> (&'a str, &'a str) {
        match self {
            Self::User { anonymous: true, .. } => (labels.hidden, ""),
            Self::User { first: None, last: None, .. } => (labels.deleted, ""),
            Self::User { phone, .. } => match self.raw_parts() {
                ("", "") => (phone.filter(|s| !s.is_empty()).unwrap_or(" "), ""),
                parts => parts,
            },
            Self::Other { title: "", fallback } => (fallback.unwrap_or(" "), ""),
            Self::Other { title, .. } => (title, ""),
        }
    }

    pub fn title(self, labels: Labels<'a>) -> Cow<'a, str> {
        Self::joined(self.title_parts(labels))
    }
}

#[derive(Clone, Copy)]
enum SortTitle<'a> {
    Borrowed(&'a str),
    Joined(usize, usize),
}

impl<'a> SortTitle<'a> {
    fn new((first, last): (&'a str, &'a str), joined: &mut String) -> Self {
        if last.is_empty() {
            return Self::Borrowed(first);
        }
        let start = joined.len();
        joined.push_str(first);
        joined.push(' ');
        joined.push_str(last);
        Self::Joined(start, joined.len())
    }

    fn text(self, joined: &'a str) -> &'a str {
        match self {
            Self::Borrowed(text) => text,
            Self::Joined(start, end) => &joined[start..end],
        }
    }
}

#[derive(Clone, Copy)]
pub struct Member<'a> {
    pub id: i64,
    pub name: Name<'a>,
}

pub fn ordered(
    members: &[Member<'_>],
    latest_authors: &[i64],
    first: Option<i64>,
    labels: Labels<'_>,
) -> Result<Vec<usize>, Refusal> {
    let mut places = HashMap::with_capacity(latest_authors.len());
    for (rank, &id) in latest_authors.iter().enumerate() {
        places.entry(id).or_insert(rank);
    }
    let mut keys = Vec::with_capacity(members.len());
    let mut joined = String::new();
    for (index, member) in members.iter().enumerate() {
        let rank = places.get(&member.id).copied().unwrap_or(usize::MAX);
        let title = if rank == usize::MAX {
            let title = SortTitle::new(member.name.title_parts(labels), &mut joined);
            let text = title.text(&joined);
            if !text.is_ascii() && composed(text) != text {
                return Err(Refusal::NameNeedsNormalization);
            }
            title
        } else {
            SortTitle::Borrowed("")
        };
        keys.push((rank, title, index));
    }
    let mut keys: Vec<_> = keys.into_iter().map(|(rank, title, index)| (rank, title.text(&joined), index)).collect();
    keys.sort_unstable();
    let mut indices: Vec<_> = keys.into_iter().map(|(_, _, i)| i).collect();
    if let Some(id) = first
        && let Some(at) = indices.iter().position(|&i| members[i].id == id)
    {
        indices[..=at].rotate_right(1);
    }
    Ok(indices)
}
