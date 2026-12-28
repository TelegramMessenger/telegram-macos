use crate::Refusal;

fn prefix(text: &str, query: &str, fold: bool) -> Result<bool, Refusal> {
    if query.is_empty() {
        return Ok(true);
    }
    if !query.is_ascii() || !text.is_ascii() {
        return Err(Refusal::NonAsciiPrefix);
    }
    let Some(head) = text.get(..query.len()) else { return Ok(false) };
    if head.ends_with('\r') && text.as_bytes().get(query.len()) == Some(&b'\n') {
        return Ok(false);
    }
    Ok(if fold { head.eq_ignore_ascii_case(query) } else { head == query })
}

fn matching(items: &[&str], query: &str, fold: bool) -> Result<Vec<usize>, Refusal> {
    if query.is_empty() {
        return Ok((0..items.len()).collect());
    }
    let mut result = Vec::new();
    for (index, item) in items.iter().enumerate() {
        if prefix(item, query, fold)? {
            result.push(index);
        }
    }
    Ok(result)
}

pub fn hashtags(recent: &[&str], query: &str) -> Result<Vec<usize>, Refusal> {
    matching(recent, query, true)
}

pub fn commands(commands: &[&str], query: &str) -> Result<Vec<usize>, Refusal> {
    matching(commands, &query.to_ascii_lowercase(), false)
}

#[derive(Clone, Copy, Eq, PartialEq)]
pub enum Kind {
    User,
    InlineBot,
    Other,
}

#[derive(Clone, Copy)]
pub struct Candidate<'a> {
    pub id: i64,
    pub kind: Kind,
    pub username: Option<&'a str>,
    pub name_matches: bool,
    pub has_raw_title: bool,
    pub deleted: bool,
}

impl Candidate<'_> {
    fn matches(self, query: &str) -> Result<bool, Refusal> {
        if self.name_matches {
            return Ok(true);
        }
        match self.username {
            Some(name) => prefix(name, query, true),
            None => Ok(false),
        }
    }

    fn offered(self, query: &str) -> Result<bool, Refusal> {
        Ok(query.is_empty() || self.matches(query)?)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Source {
    Paired,
    Recent(usize),
    Member(usize),
    Account,
    Chat(usize),
}

pub fn mentions(
    members: &[Candidate<'_>],
    recent: &[(Candidate<'_>, f64)],
    paired: Option<Candidate<'_>>,
    query: &str,
    account: i64,
    channel: bool,
) -> Result<Vec<Source>, Refusal> {
    let mut result = Vec::new();
    let mut pinned = None;
    if let Some(bot) = paired
        && bot.offered(query)?
    {
        result.push(Source::Paired);
        pinned = Some(bot.id);
    }
    for (i, &(bot, score)) in recent.iter().enumerate() {
        if score >= 0.14 && Some(bot.id) != pinned && bot.matches(query)? {
            result.push(Source::Recent(i));
        }
    }
    for (i, member) in members.iter().enumerate() {
        if member.id != account
            && Some(member.id) != pinned
            && member.has_raw_title
            && !(channel && member.kind == Kind::User)
            && member.offered(query)?
        {
            result.push(Source::Member(i));
        }
    }
    Ok(result)
}

#[derive(Clone, Copy)]
pub struct Search {
    pub includes_nameless: bool,
    pub includes_inline_bots: bool,
    pub excluded: Option<i64>,
}

pub fn searched_mentions(
    members: &[Candidate<'_>],
    chats: &[Candidate<'_>],
    account: Option<Candidate<'_>>,
    query: &str,
    search: Search,
) -> Result<Vec<Source>, Refusal> {
    let mut result = Vec::new();
    let account = account.filter(|me| !members.iter().any(|peer| peer.id == me.id));
    let peers = account
        .into_iter()
        .map(|me| (Source::Account, me))
        .chain(members.iter().enumerate().map(|(i, &peer)| (Source::Member(i), peer)))
        .chain(chats.iter().enumerate().map(|(i, &peer)| (Source::Chat(i), peer)));
    for (source, peer) in peers {
        if (search.includes_nameless || peer.username.is_some_and(|s| !s.is_empty()))
            && Some(peer.id) != search.excluded
            && (search.includes_inline_bots || peer.kind != Kind::InlineBot)
            && !peer.deleted
            && peer.offered(query)?
        {
            result.push(source);
        }
    }
    Ok(result)
}
