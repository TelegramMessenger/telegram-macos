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
    fn joined(first: Option<&'a str>, last: Option<&'a str>) -> Cow<'a, str> {
        match (first.unwrap_or_default(), last.unwrap_or_default()) {
            ("", name) | (name, "") => Cow::Borrowed(name),
            (first, last) => Cow::Owned(format!("{first} {last}")),
        }
    }

    pub fn raw(self) -> Cow<'a, str> {
        match self {
            Self::User { first, last, .. } => Self::joined(first, last),
            Self::Other { title, .. } => Cow::Borrowed(title),
        }
    }

    pub fn title(self, labels: Labels<'a>) -> Cow<'a, str> {
        match self {
            Self::User { anonymous: true, .. } => labels.hidden.into(),
            Self::User { first: None, last: None, .. } => labels.deleted.into(),
            Self::User { phone, .. } => {
                let name = self.raw();
                if name.is_empty() { phone.filter(|s| !s.is_empty()).unwrap_or(" ").into() } else { name }
            }
            Self::Other { title: "", fallback } => fallback.unwrap_or(" ").into(),
            Self::Other { title, .. } => title.into(),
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
    for (index, member) in members.iter().enumerate() {
        let rank = places.get(&member.id).copied().unwrap_or(usize::MAX);
        let title = if rank == usize::MAX {
            let title = member.name.title(labels);
            if !title.is_ascii() && composed(&title) != title {
                return Err(Refusal::NameNeedsNormalization);
            }
            title
        } else {
            Cow::Borrowed("")
        };
        keys.push((rank, title, index));
    }
    keys.sort_unstable();
    let mut indices: Vec<_> = keys.into_iter().map(|(_, _, i)| i).collect();
    if let Some(id) = first
        && let Some(at) = indices.iter().position(|&i| members[i].id == id)
    {
        indices[..=at].rotate_right(1);
    }
    Ok(indices)
}
