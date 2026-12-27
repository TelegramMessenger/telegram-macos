use crate::assets::write_userpic;
use crate::escape::Marks;
use crate::number::write_integer;
use crate::template::Template;
use telegram_characters::extends_the_last;

#[derive(Clone, Copy, Debug)]
pub struct Account<'a> {
    pub name: &'a str,
    pub photo: Option<&'a str>,
    pub color_index: i64,
    pub initials: &'a str,
}

#[derive(Clone, Copy, Debug)]
pub struct MenuItem<'a> {
    pub title: &'a str,
    pub counter: Option<&'a str>,
    pub href: &'a str,
}

#[derive(Clone, Copy, Debug)]
pub struct ListEntry<'a> {
    pub color_index: i64,
    pub initials: &'a str,
    pub title: &'a str,
    pub subtitle: Option<&'a str>,
    pub info: &'a [&'a str],
    pub href: Option<&'a str>,
    pub photo: Option<&'a str>,
}

#[derive(Clone, Copy, Debug)]
pub struct IndexPage<'a> {
    pub title: &'a str,
    pub account: Option<Account<'a>>,
    pub menu: &'a [MenuItem<'a>],
    pub chats_header: Option<&'a str>,
    pub chats: &'a [ListEntry<'a>],
}

#[derive(Clone, Copy, Debug)]
pub struct InfoRow<'a> {
    pub label: &'a str,
    pub value: &'a str,
}

#[derive(Clone, Copy, Debug)]
pub struct Profile<'a> {
    pub title: &'a str,
    pub color_index: i64,
    pub initials: &'a str,
    pub photos: &'a [&'a str],
    pub rows: &'a [InfoRow<'a>],
}

#[derive(Clone, Copy, Debug)]
pub struct Story<'a> {
    pub media: Option<&'a str>,
    pub thumbnail: Option<&'a str>,
    pub is_video: bool,
    pub caption: &'a str,
    pub date: &'a str,
    pub color_index: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct ChatEntry<'a> {
    pub color_index: i64,
    pub initials: &'a str,
    pub title: &'a str,
    pub subtitle: Option<&'a str>,
    pub href: &'a str,
    pub photo: Option<&'a str>,
}

fn put(html: &str, out: &mut Vec<u8>) {
    out.extend_from_slice(html.as_bytes());
}

fn block(text: Option<&str>, class: &str, out: &mut Vec<u8>) {
    if let Some(text) = text.filter(|text| !text.is_empty()) {
        for html in ["<div class=\"", class, "\">"] {
            put(html, out);
        }
        Marks::Page.write(text, out);
        put("</div>\n", out);
    }
}

fn wrap(before: &str, text: &str, after: &str, out: &mut Vec<u8>) {
    put(before, out);
    Marks::Page.write(text, out);
    put(after, out);
}

type Write<'a> = &'a dyn Fn(&mut Vec<u8>);

fn page(title: &str, class: &str, header: Write, body: Write) -> Vec<u8> {
    let mut out = Vec::new();
    Template::Overview.write(&mut out, |name, out| match name {
        "title" => Marks::Page.write(title, out),
        "header" => header(out),
        "bodyClass" => put(class, out),
        "body" => body(out),
        _ => {}
    });
    out
}

fn inner_page(title: &str, class: &str, body: Write) -> Vec<u8> {
    let header = |out: &mut Vec<u8>| {
        put("<div class=\"page_header\">\n<a class=\"content\" href=\"export_results.html\">\n", out);
        wrap("<div class=\"text bold\">", title, "</div>\n</a>\n</div>", out);
    };
    page(title, class, &header, body)
}

pub fn index_page(index: &IndexPage) -> Vec<u8> {
    let header = |out: &mut Vec<u8>| {
        let Some(account) = index.account.filter(|account| !account.name.is_empty()) else {
            put("<div class=\"page_header\">\n<div class=\"content\">\n", out);
            return wrap("<div class=\"text bold\">", index.title, "</div>\n</div>\n</div>", out);
        };
        put("<div class=\"page_header chat_header\">\n<div class=\"content bubble\">\n", out);
        write_userpic(account.color_index, account.initials, account.photo, 44, out);
        wrap("<div class=\"body\">\n<div class=\"name bold\">", account.name, "</div>\n", out);
        wrap("<div class=\"subtitle details\">", index.title, "</div>\n</div>\n</div>\n</div>", out);
    };
    let body = |out: &mut Vec<u8>| {
        Template::IndexBody.write(out, |name, out| match name {
            "sections" => index.menu.iter().for_each(|item| section(item, out)),
            "chats" if !index.chats.is_empty() => {
                block(index.chats_header, "page_about details with_divider", out);
                list(index.chats, out);
            }
            _ => {}
        });
    };
    page(index.title, " list_page", &header, &body)
}

fn section(item: &MenuItem, out: &mut Vec<u8>) {
    Template::MenuItem.write(out, |name, out| match name {
        "href" => Marks::Page.write(item.href, out),
        "counter" => block(item.counter, "counter details", out),
        "label" => Marks::Page.write(item.title, out),
        _ => {}
    });
}

pub fn profile_page(profile: &Profile) -> Vec<u8> {
    let avatar = |out: &mut Vec<u8>| match profile.photos.first() {
        Some(photo) => {
            wrap("<a class=\"photo_wrap\" href=\"", photo, "\">\n<img class=\"userpic\" ", out);
            wrap("style=\"width: 96px; height: 96px\" src=\"", photo, "\"/>\n</a>\n", out);
        }
        None => write_userpic(profile.color_index, profile.initials, None, 96, out),
    };
    let more_photos = |out: &mut Vec<u8>| {
        if let [_, photos @ ..] = profile.photos
            && !photos.is_empty()
        {
            put("<div class=\"profile_photos\">\n", out);
            for photo in photos {
                wrap("<a class=\"photo_wrap\" href=\"", photo, "\">\n", out);
                wrap("<img class=\"profile_photo_thumb\" src=\"", photo, "\"/>\n</a>\n", out);
            }
            put("</div>\n", out);
        }
    };
    inner_page(profile.title, "", &|out| {
        Template::Profile.write(out, |name, out| match name {
            "avatar" => avatar(out),
            "rows" => profile.rows.iter().filter(|row| !row.value.is_empty()).for_each(|row| info_row(row, out)),
            "photos" => more_photos(out),
            _ => {}
        });
    })
}

fn info_row(row: &InfoRow, out: &mut Vec<u8>) {
    Template::ProfileRow.write(out, |name, out| match name {
        "label" => Marks::Page.write(row.label, out),
        "value" => {
            let mut lines = row.value.split('\n');
            Marks::Page.write(lines.next().unwrap_or_default(), out);
            for line in lines {
                put(if line.starts_with(extends_the_last) { "\n" } else { "<br>" }, out);
                Marks::Page.write(line, out);
            }
        }
        _ => {}
    });
}

pub fn list_page(title: &str, about: Option<&str>, entries: &[ListEntry]) -> Vec<u8> {
    inner_page(title, " list_page", &|out| {
        block(about, "page_about details", out);
        list(entries, out);
    })
}

fn list(entries: &[ListEntry], out: &mut Vec<u8>) {
    put("<div class=\"entry_list\">\n", out);
    for entry in entries {
        Template::Entry.write(out, |name, out| match name {
            "tag" => put(if entry.href.is_some() { "a" } else { "div" }, out),
            "linkClass" if entry.href.is_some() => put(" block_link", out),
            "href" => {
                if let Some(href) = entry.href {
                    put(" href=\"", out);
                    Marks::Path.write(href, out);
                    put("\"", out);
                }
            }
            "avatar" => write_userpic(entry.color_index, entry.initials, entry.photo, 48, out),
            "name" => Marks::Page.write(entry.title, out),
            "details" => {
                block(entry.subtitle, "subname details", out);
                entry.info.iter().for_each(|info| block(Some(info), "info details", out));
            }
            _ => {}
        });
    }
    put("</div>\n", out);
}

pub fn stories_page(title: &str, about: Option<&str>, stories: &[Story]) -> Vec<u8> {
    inner_page(title, " list_page", &|out| {
        block(about, "page_about details", out);
        put("<div class=\"stories_grid\">\n", out);
        stories.iter().for_each(|story| story_cell(story, out));
        put("</div>\n", out);
    })
}

fn story_cell(story: &Story, out: &mut Vec<u8>) {
    let picture = story.thumbnail.or(story.media);
    Template::StoryCell.write(out, |name, out| match name {
        "tag" => put(if story.media.is_some() { "a" } else { "div" }, out),
        "class" => match (picture, story.media) {
            (None, _) => {
                put(" story_placeholder userpic", out);
                write_integer(story.color_index % 8 + 1, out);
            }
            (_, Some(_)) => put(if story.is_video { " video_file_wrap" } else { " photo_wrap" }, out),
            _ => {}
        },
        "attributes" => {
            if let Some(media) = story.media {
                wrap(" href=\"", media, "\"", out);
                if !story.caption.is_empty() {
                    wrap(" data-caption=\"", story.caption, "\"", out);
                }
            }
        }
        "body" => {
            if let Some(picture) = picture {
                wrap("<img class=\"story_thumb\" src=\"", picture, "\"/>\n", out);
                put(if story.is_video { "<div class=\"story_play\"></div>\n" } else { "" }, out);
                block(Some(story.date), "story_date_badge", out);
            } else {
                block(Some(if story.is_video { "Video" } else { "Photo" }), "story_type", out);
                block(Some(story.date), "story_date", out);
            }
        }
        _ => {}
    });
}

pub fn chats_page(title: &str, chats: &[ChatEntry]) -> Vec<u8> {
    let mut out = Vec::new();
    Template::ChatsPane.write(&mut out, |name, out| match name {
        "title" => Marks::Page.write(title, out),
        "sidebar" => {
            put("<div class=\"dialog_list\">\n", out);
            for (index, chat) in chats.iter().enumerate() {
                dialog(chat, index == 0, out);
            }
            put("</div>\n", out);
        }
        "initialPage" => Marks::Path.write(chats.first().map_or("", |chat| chat.href), out),
        _ => {}
    });
    out
}

fn dialog(chat: &ChatEntry, is_active: bool, out: &mut Vec<u8>) {
    Template::Dialog.write(out, |name, out| match name {
        "active" if is_active => put(" active", out),
        "href" => Marks::Path.write(chat.href, out),
        "avatar" => write_userpic(chat.color_index, chat.initials, chat.photo, 48, out),
        "name" => Marks::Page.write(chat.title, out),
        "subtitle" => block(chat.subtitle, "subname details", out),
        _ => {}
    });
}
