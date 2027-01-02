use std::borrow::Cow;
use crate::text::{after, cut_at, eq_lowercased, find, lowercased, lowercased_cow, split, starts_alone, until};
use crate::{Link, Options};
use telegram_characters::cluster_end;

pub const SITES: [&str; 3] = ["telegram.me", "telegram.dog", "t.me"];
const LONGEST_NAME: usize = 32;
const RESERVED: [&str; 25] = [
    "addemoji", "addlist", "addstickers", "addstyle", "addtheme", "auction", "auth", "boost", "call", "confirmphone",
    "contact", "giftcode", "invoice", "joinchat", "login", "m", "nft", "proxy", "setlanguage", "share", "socks", "web",
    "a", "k", "z",
];

pub struct Address<'a> {
    pub scheme: Option<&'a str>,
    pub host: Option<&'a str>,
    pub path: &'a str,
    pub is_bare: bool,
    pub items: Vec<(&'a str, Option<&'a str>)>,
}

impl Address<'_> {
    fn is_scheme(&self, scheme: &str) -> bool {
        self.scheme.is_some_and(|own| eq_lowercased(own, scheme))
    }

    fn is_host(&self, host: &str) -> bool {
        self.host.is_some_and(|own| eq_lowercased(own, host))
    }

    fn is_web(&self) -> bool {
        (self.is_scheme("http") || self.is_scheme("https")) && SITES.iter().any(|site| self.is_host(site))
    }

    fn values(&self, name: &str) -> impl Iterator<Item = Option<&str>> {
        self.items.iter().filter(move |(key, _)| *key == name).map(|(_, value)| *value)
    }

    fn bot_invite(&self) -> Option<Link> {
        let name = if self.is_scheme("tg") && self.is_host("botinvite") {
            let mut names = self.values("username");
            names.next().flatten().filter(|_| self.path.is_empty() && names.next().is_none())
        } else if self.is_web() {
            after(self.path, "/botinvite/").map(Some).or((self.path == "/botinvite").then_some(None))?
        } else {
            return None;
        };
        let is_name = |name: &&str| {
            (1..=LONGEST_NAME).contains(&name.len()) && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'_')
        };
        let name = name.filter(is_name).filter(|_| self.is_bare);
        Some(name.map_or(Link::Nothing, |name| Link::BotInvite { name: name.to_owned() }))
    }

    fn contact(&self) -> Option<Link> {
        let token = if self.is_scheme("tg") {
            self.values("token").next()?.filter(|_| self.is_host("contact") && self.path.is_empty())
        } else {
            after(self.path, "/contact/").filter(|token| self.is_web() && find(token, "/").is_none())
        };
        let token = token.filter(|token| !token.is_empty() && self.is_bare)?.to_owned();
        let free = self.values("free").next().flatten().filter(|free| !free.is_empty()).map(str::to_owned);
        Some(Link::Contact { token, free })
    }

    pub fn link(&self, options: Options, confirms: bool) -> Option<Link> {
        let link = self.bot_invite().or_else(|| self.contact())?;
        Some(if link == Link::Nothing || options.has_context && options.has_open_info {
            link
        } else if self.is_scheme("tg") {
            Link::Nothing
        } else {
            Link::External { confirms }
        })
    }
}

pub fn telegram_address(link: &str) -> String {
    let schemed = with_small_scheme(link);
    let wholed = with_whole_scheme(&schemed);
    match with_small_host(&wholed) {
        Cow::Owned(out) => out,
        Cow::Borrowed(_) => match wholed {
            Cow::Owned(out) => out,
            Cow::Borrowed(_) => schemed.into_owned(),
        },
    }
}

pub fn has_subdomain(link: &str) -> bool {
    find(link, ".t.me").is_some()
}

pub fn web_path(link: &str) -> Option<usize> {
    let rest = ["tg://", "http://", "https://", "//"].iter().find_map(|scheme| link.strip_prefix(scheme)).unwrap_or(link);
    let path = SITES.iter().find_map(|site| rest.strip_prefix(site)?.strip_prefix('/'))?;
    find(&link[link.len() - path.len() - 1..], "/").filter(|at| *at == 0).map(|_| path.len())
}

pub fn without_subdomain(link: &str, host: Option<&str>, has_scheme: bool) -> Option<String> {
    let mut parts = split(host?, '.');
    let (Some(name), Some("t"), Some("me"), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else {
        return None;
    };
    let small = lowercased_cow(name);
    let start = find(link, "://")
        .filter(|&at| has_scheme && cut_at(link, &['/', '?', '#']).is_none_or(|end| at < end))
        .map_or(0, |at| at + 3);
    let page = &link[start + until(&link[start..], &['/', '?', '#']).len()..];
    let page = if after(page, "/?").is_some() { &page[1..] } else { page };
    if small == "www" {
        return Some(format!("https://t.me{page}"));
    }
    (name.len() > 1 && !RESERVED.contains(&small.as_ref())).then(|| format!("https://t.me/{name}{page}"))
}

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut at = 0;
    std::iter::from_fn(move || {
        let start = at;
        at = cluster_end(text, start);
        text.get(start..at).filter(|cluster| !cluster.is_empty())
    })
}

fn with_small_scheme(link: &str) -> Cow<'_, str> {
    let scheme = cut_at(link, &[':']).map_or("", |at| &link[..at]);
    let is_scheme = if scheme.is_ascii() {
        let bytes = scheme.as_bytes();
        bytes.len() >= 2
            && bytes[0].is_ascii_alphabetic()
            && bytes.iter().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'-'))
    } else {
        scheme.starts_with(char::is_alphabetic)
            && clusters(scheme).nth(1).is_some()
            && clusters(scheme).all(|part| part.starts_with(char::is_alphanumeric) || matches!(part, "+" | "-"))
    };
    if !is_scheme {
        return Cow::Borrowed(link);
    }
    if scheme.is_ascii() {
        if !scheme.bytes().any(|byte| byte.is_ascii_uppercase()) {
            return Cow::Borrowed(link);
        }
        let mut out = link.to_owned();
        out[..scheme.len()].make_ascii_lowercase();
        return Cow::Owned(out);
    }
    Cow::Owned(lowercased(scheme) + &link[scheme.len()..])
}

fn with_whole_scheme(link: &str) -> Cow<'_, str> {
    match after(link, "tg:") {
        Some(rest) if after(rest, "/").is_none() => Cow::Owned(format!("tg://{rest}")),
        _ => Cow::Borrowed(link),
    }
}

fn with_small_host(link: &str) -> Cow<'_, str> {
    let start = match find(link, "://").filter(|&at| cut_at(link, &['/', '?', '#']).is_none_or(|end| at < end)) {
        Some(at) if matches!(&link[..at], "http" | "https") => at + 3,
        Some(_) => return Cow::Borrowed(link),
        None => 0,
    };
    let authority = until(&link[start..], &['/', '?', '#']);
    let site = split(authority, '@').last().unwrap_or(authority);
    let host = until(site, &[':']);
    let small = lowercased_cow(host);
    let end = start + authority.len() - site.len() + host.len();
    let length = if SITES.contains(&small.as_ref()) {
        host.len()
    } else if small.ends_with(".t.me") && starts_alone(host, host.len() - 5) {
        5
    } else {
        return Cow::Borrowed(link);
    };
    let target = &link[end - length..end];
    if target.is_ascii() {
        if !target.bytes().any(|byte| byte.is_ascii_uppercase()) {
            return Cow::Borrowed(link);
        }
        let mut out = link.to_owned();
        out[end - length..end].make_ascii_lowercase();
        return Cow::Owned(out);
    }
    Cow::Owned(format!("{}{}{}", &link[..end - length], lowercased(target), &link[end..]))
}
