use crate::escape::Marks;
use crate::number::write_integer;
use crate::template::{Template, file, load};
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug)]
pub struct Colors<'a> {
    pub background: &'a str,
    pub text: &'a str,
    pub secondary_text: &'a str,
    pub accent: &'a str,
    pub link: &'a str,
    pub surface: &'a str,
    pub border: &'a str,
}

static STYLE: LazyLock<String> =
    LazyLock::new(|| load(file!("base.css"), false) + "\n" + &load(file!("overrides.css"), false));
static SCRIPT: LazyLock<String> =
    LazyLock::new(|| load(file!("script.js"), false) + "\n" + &load(file!("lightbox.js"), false));

pub fn script() -> &'static str {
    &SCRIPT
}

pub fn style(colors: Option<&Colors>) -> Vec<u8> {
    let mut out = STYLE.as_bytes().to_vec();
    if let Some(colors) = colors {
        out.push(b'\n');
        Template::ThemeStyle.write(&mut out, |name, out| {
            let color = match name {
                "background" => colors.background,
                "text" => colors.text,
                "secondaryText" => colors.secondary_text,
                "accent" => colors.accent,
                "link" => colors.link,
                "surface" => colors.surface,
                "border" => colors.border,
                _ => "",
            };
            out.extend_from_slice(color.as_bytes());
        });
    }
    out.push(b'\n');
    let accent = colors.map_or("#4098f0", |colors| colors.accent);
    Template::ModernStyle.write(&mut out, |_, out| out.extend_from_slice(accent.as_bytes()));
    out
}

pub fn userpic(color_index: i64, initials: &str, photo: Option<&str>, size: u32) -> Vec<u8> {
    let mut out = Vec::new();
    write_userpic(color_index, initials, photo, size, &mut out);
    out
}

pub(crate) fn write_userpic(color_index: i64, initials: &str, photo: Option<&str>, size: u32, out: &mut Vec<u8>) {
    let write_size = |before: &str, out: &mut Vec<u8>| {
        out.extend_from_slice(before.as_bytes());
        write_integer(size.into(), out);
    };
    if let Some(photo) = photo.filter(|photo| !photo.is_empty()) {
        write_size("<img class=\"userpic\" style=\"width: ", out);
        write_size("px; height: ", out);
        out.extend_from_slice(b"px\" src=\"");
        Marks::Path.write(photo, out);
        return out.extend_from_slice(b"\"/>\n");
    }
    out.extend_from_slice(b"<div class=\"userpic userpic");
    write_integer(color_index % 8 + 1, out);
    write_size("\" style=\"width: ", out);
    write_size("px; height: ", out);
    write_size("px\">\n<div class=\"initials\" style=\"line-height: ", out);
    out.extend_from_slice(b"px\">");
    Marks::Page.write(initials, out);
    out.extend_from_slice(b"</div>\n</div>\n");
}
