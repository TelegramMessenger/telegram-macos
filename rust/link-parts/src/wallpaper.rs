use crate::query::Query;
use crate::text::{find, split, until};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Wallpaper {
    pub slug: Option<String>,
    pub has_settings: bool,
    pub colors: Vec<u32>,
    pub is_blurred: bool,
    pub intensity: Option<i32>,
    pub rotation: Option<i32>,
}

fn colors(text: &str) -> Vec<u32> {
    let parts: Vec<_> = split(text, '~').collect();
    if parts.len() > 1 {
        return parts.into_iter().filter_map(color).collect();
    }
    let parts: Vec<_> = split(text, '-').collect();
    if parts.len() > 2 { Vec::new() } else { parts.into_iter().filter_map(color).collect() }
}

fn color(text: &str) -> Option<u32> {
    let is_plain = |byte: u8| byte == b'#' || byte.is_ascii_hexdigit();
    if !(6..=8).contains(&text.len()) || !text.bytes().all(is_plain) {
        return None;
    }
    let scan = |digits: &str| u32::from_str_radix(until(digits, &['#']), 16).ok();
    let rgb = scan(&text[..6])?;
    let alpha = if text.len() == 8 { scan(&text[6..]).unwrap_or(0) } else { 0xff };
    Some(alpha << 24 | rgb)
}

impl Wallpaper {
    fn read(query: &Query, slug: Option<String>, source: &str) -> Self {
        Self {
            slug,
            has_settings: true,
            colors: colors(source),
            is_blurred: query.get("mode").is_some_and(|mode| find(mode, "blur").is_some()),
            intensity: query.get("intensity").map_or(Some(80), |value| value.parse().ok()),
            rotation: rotation(query),
        }
    }

    pub(crate) fn web(value: &str) -> Self {
        let component = until(value, &['?', '/']);
        let query = Query::read(value, false);
        let is_slug = find(component, "~").is_none() && component.encode_utf16().count() >= 27;
        let slug = if is_slug { component.to_owned() } else { String::new() };
        let mut wallpaper = Self::read(&query, Some(slug), query.filled("bg_color").unwrap_or(component));
        if !is_slug && !wallpaper.colors.is_empty() {
            wallpaper.slug = None;
        }
        wallpaper
    }

    pub(crate) fn scheme(query: &Query) -> Option<Self> {
        if let Some(slug) = query.owned("slug") {
            return Some(Self::read(query, Some(slug), query.get("bg_color").unwrap_or("")));
        }
        let source = ["gradient", "color", "bg_color"].iter().find_map(|key| query.get(key))?;
        let colors = colors(source);
        let rotation = rotation(query);
        (!colors.is_empty()).then_some(Self {
            slug: None,
            has_settings: false,
            colors,
            is_blurred: false,
            intensity: None,
            rotation,
        })
    }
}

fn rotation(query: &Query) -> Option<i32> {
    query.get("rotation")?.parse().ok().filter(|value| (0..=315).contains(value) && value % 45 == 0)
}
