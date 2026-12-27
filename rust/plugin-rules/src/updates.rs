const PREFIX: &str = "https://github.com/";

#[derive(Debug, PartialEq)]
pub struct Repository<'a> {
    pub owner: &'a str,
    pub name: &'a str,
}

fn segment(s: &str, limit: usize) -> bool {
    (1..=limit).contains(&s.len())
        && !matches!(s, "." | "..")
        && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_'))
}

fn parts<'a>(items: &mut impl Iterator<Item = &'a str>) -> Option<Repository<'a>> {
    let owner = items.next()?;
    let name = items.next()?;
    if !(1..=39).contains(&owner.len())
        || owner.starts_with('-')
        || owner.ends_with('-')
        || !owner.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
        || !segment(name, 100)
        || name.as_bytes().last_chunk::<4>().is_some_and(|s| s.eq_ignore_ascii_case(b".git"))
    {
        return None;
    }
    Some(Repository { owner, name })
}

pub fn repository(text: &str) -> Option<Repository<'_>> {
    if text.len() > 160 {
        return None;
    }
    let mut items = text.strip_prefix(PREFIX)?.split('/');
    let repo = parts(&mut items)?;
    items.next().is_none().then_some(repo)
}

pub fn folder(path: &str) -> bool {
    path.len() <= 200 && path.split('/').enumerate().all(|(i, s)| i < 8 && segment(s, 100))
}

pub fn release_asset(text: &str, expected: Option<&Repository<'_>>) -> bool {
    if text.len() > 512 {
        return false;
    }
    let Some(rest) = text.strip_prefix(PREFIX) else { return false };
    let mut items = rest.split('/');
    let Some(repo) = parts(&mut items) else { return false };
    expected.is_none_or(|r| r.owner.eq_ignore_ascii_case(repo.owner) && r.name.eq_ignore_ascii_case(repo.name))
        && items.next() == Some("releases")
        && items.next() == Some("download")
        && items.next().is_some_and(|s| segment(s, 128))
        && items.next().is_some_and(|s| segment(s, 128) && s.ends_with(".loomplugin"))
        && items.next().is_none()
}

pub fn allowed_host(
    scheme: &str,
    host: &str,
    encoded_host: &str,
    port: Option<i64>,
    credentials: bool,
    fragment: bool,
) -> bool {
    scheme == "https"
        && host == encoded_host
        && !credentials
        && !fragment
        && matches!(port, None | Some(443))
        && matches!(
            host,
            "github.com"
                | "raw.githubusercontent.com"
                | "objects.githubusercontent.com"
                | "release-assets.githubusercontent.com"
        )
}
