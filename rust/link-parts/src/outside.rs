use crate::text::{cut_at, ends_alone, find, is_blank, split};
use telegram_characters::cluster_end;

const SCHEMES: [&str; 4] = ["http:", "https:", "ftp:", "mailto:"];
const SHORT_SCHEME: usize = 10;

pub fn outside_address(link: &str) -> String {
    let link = link.trim_matches(is_blank);
    if is_email(link) {
        return format!("mailto:{link}");
    }
    let page = cut_at(link, &['#']).map_or(link.len(), |at| at + 1);
    let address = link[..page].to_owned() + &split(&link[page..], '#').collect::<Vec<_>>().join("%23");
    let is_complete = SCHEMES.iter().any(|scheme| starts_with(&address, scheme))
        || find(&address, "://").is_some_and(|at| may_be_scheme(&address[..at]));
    if is_complete { address } else { format!("http://{address}") }
}

fn is_email(link: &str) -> bool {
    let Some((name, site)) = link.split_once('@') else { return false };
    let Some((site, zone)) = site.rsplit_once('.') else { return false };
    let is_filled = |text: &str, others: &[u8]| {
        !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_alphanumeric() || others.contains(&byte))
    };
    is_filled(name, b"._%+-")
        && is_filled(site, b".-")
        && (2..=64).contains(&zone.len())
        && zone.bytes().all(|byte| byte.is_ascii_alphabetic())
}

fn starts_with(address: &str, scheme: &str) -> bool {
    address.get(..scheme.len()).is_some_and(|start| start.eq_ignore_ascii_case(scheme))
        && ends_alone(address, scheme.len())
}

fn may_be_scheme(text: &str) -> bool {
    let is_name = text.starts_with(|first: char| first.is_ascii_alphabetic())
        && text.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'-'));
    is_name || (0..SHORT_SCHEME).fold(0, |end, _| cluster_end(text, end)) == text.len()
}
