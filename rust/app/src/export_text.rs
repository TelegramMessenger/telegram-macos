use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::Mutex;
use telegram_export_text::{
    Account, AutoDownloadRule, ChatEntry, ChatStream, Colors, ExportName, IndexPage, InfoRow, JsonText, LengthUnit,
    ListEntry, Marks, MenuItem, Node, PreparedDownloadName, Profile, Story, SystemKind, auto_download_allowed,
    can_open_risky_extension, chat_footer, chat_header, chat_media, chat_message, chat_service, chats_page,
    clamp_downloaded_timestamp, download_candidate, escape, finish_download_name, index_page, is_allowed_href,
    is_danger_auto_download_extension, is_document, is_risky_file_extension, is_risky_for_linux, is_risky_for_system,
    is_risky_for_windows,
    is_windows_device_name, list_page, neutral_suffix, path_starts_with, prepare_download_name, profile_page,
    restore_folder_parents, saved_file_verdict, script, single_message_html, single_message_runs, single_rich_body,
    stories_page, style, windows_component,
};

border! {
    answer telegram_export_text_escape = escape_text;
    answer telegram_export_text_style = render_style;
    answer telegram_export_text_script = render_script;
    answer telegram_export_text_page = render_page;
    answer telegram_export_text_name = run_name;
    answer telegram_export_text_json_open = json_open;
    answer telegram_export_text_json_step = json_step;
    answer telegram_export_text_chat = run_chat;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&byte, tail) = rest.split_first()?;
    *rest = tail;
    Some(byte)
}

fn read_bool(rest: &mut &[u8]) -> Option<bool> {
    match read_u8(rest)? {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    }
}

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
}

fn read_i32(rest: &mut &[u8]) -> Option<i32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(i32::from_le_bytes(*head))
}

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_f64(rest: &mut &[u8]) -> Option<f64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(f64::from_le_bytes(*head))
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = usize::try_from(read_u32(rest)?).ok()?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn read_opt_str<'a>(rest: &mut &'a [u8]) -> Option<Option<&'a str>> {
    Some(if read_bool(rest)? { Some(read_str(rest)?) } else { None })
}

fn push_str(out: &mut Vec<u8>, s: &str) -> Option<()> {
    out.extend_from_slice(&u32::try_from(s.len()).ok()?.to_le_bytes());
    out.extend_from_slice(s.as_bytes());
    Some(())
}

fn read_list_entries<'a>(rest: &mut &'a [u8]) -> Option<(Vec<Vec<&'a str>>, Vec<(i64, &'a str, &'a str, Option<&'a str>, Option<&'a str>, Option<&'a str>)>)> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() / 16 {
        return None;
    }
    let mut infos = Vec::with_capacity(count);
    let mut rows = Vec::with_capacity(count);
    for _ in 0..count {
        let color = read_i64(rest)?;
        let initials = read_str(rest)?;
        let title = read_str(rest)?;
        let subtitle = read_opt_str(rest)?;
        let info_count = usize::try_from(read_u32(rest)?).ok()?;
        if info_count > rest.len() / 4 {
            return None;
        }
        let mut info = Vec::with_capacity(info_count);
        for _ in 0..info_count {
            info.push(read_str(rest)?);
        }
        let href = read_opt_str(rest)?;
        let photo = read_opt_str(rest)?;
        infos.push(info);
        rows.push((color, initials, title, subtitle, href, photo));
    }
    Some((infos, rows))
}

fn build_list_entries<'a>(
    infos: &'a [Vec<&'a str>],
    rows: &[(i64, &'a str, &'a str, Option<&'a str>, Option<&'a str>, Option<&'a str>)],
) -> Vec<ListEntry<'a>> {
    rows.iter()
        .zip(infos)
        .map(|(&(color_index, initials, title, subtitle, href, photo), info)| ListEntry {
            color_index,
            initials,
            title,
            subtitle,
            info,
            href,
            photo,
        })
        .collect()
}

pub fn escape_text(marks: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mode = match marks {
            0 => Marks::Page,
            1 => Marks::Lines,
            2 => Marks::Rich,
            3 => Marks::Attribute,
            4 => Marks::Path,
            5 => Marks::Script,
            _ => return None,
        };
        let text = std::str::from_utf8(input).ok()?;
        Some(escape(text, mode).into_owned())
    })
}

pub fn render_style(has_colors: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match has_colors {
        0 => input.is_empty().then(|| style(None)),
        1 => {
            let colors = Colors {
                background: read_str(&mut input)?,
                text: read_str(&mut input)?,
                secondary_text: read_str(&mut input)?,
                accent: read_str(&mut input)?,
                link: read_str(&mut input)?,
                surface: read_str(&mut input)?,
                border: read_str(&mut input)?,
            };
            input.is_empty().then(|| style(Some(&colors)))
        }
        _ => None,
    })
}

pub fn render_script(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(script().as_bytes().to_vec()))
}

pub fn render_page(kind: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match kind {
        0 => {
            let title = read_str(&mut input)?;
            let account = if read_bool(&mut input)? {
                Some(Account {
                    name: read_str(&mut input)?,
                    photo: read_opt_str(&mut input)?,
                    color_index: read_i64(&mut input)?,
                    initials: read_str(&mut input)?,
                })
            } else {
                None
            };
            let menu_count = usize::try_from(read_u32(&mut input)?).ok()?;
            if menu_count > input.len() / 9 {
                return None;
            }
            let mut menu = Vec::with_capacity(menu_count);
            for _ in 0..menu_count {
                menu.push(MenuItem {
                    title: read_str(&mut input)?,
                    counter: read_opt_str(&mut input)?,
                    href: read_str(&mut input)?,
                });
            }
            let chats_header = read_opt_str(&mut input)?;
            let (infos, rows) = read_list_entries(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let chats = build_list_entries(&infos, &rows);
            Some(index_page(&IndexPage { title, account, menu: &menu, chats_header, chats: &chats }))
        }
        1 => {
            let title = read_str(&mut input)?;
            let color_index = read_i64(&mut input)?;
            let initials = read_str(&mut input)?;
            let photo_count = usize::try_from(read_u32(&mut input)?).ok()?;
            if photo_count > input.len() / 4 {
                return None;
            }
            let mut photos = Vec::with_capacity(photo_count);
            for _ in 0..photo_count {
                photos.push(read_str(&mut input)?);
            }
            let row_count = usize::try_from(read_u32(&mut input)?).ok()?;
            if row_count > input.len() / 8 {
                return None;
            }
            let mut rows = Vec::with_capacity(row_count);
            for _ in 0..row_count {
                rows.push(InfoRow { label: read_str(&mut input)?, value: read_str(&mut input)? });
            }
            input.is_empty().then(|| profile_page(&Profile { title, color_index, initials, photos: &photos, rows: &rows }))
        }
        2 => {
            let title = read_str(&mut input)?;
            let about = read_opt_str(&mut input)?;
            let (infos, rows) = read_list_entries(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let entries = build_list_entries(&infos, &rows);
            Some(list_page(title, about, &entries))
        }
        3 => {
            let title = read_str(&mut input)?;
            let about = read_opt_str(&mut input)?;
            let count = usize::try_from(read_u32(&mut input)?).ok()?;
            if count > input.len() / 16 {
                return None;
            }
            let mut stories = Vec::with_capacity(count);
            for _ in 0..count {
                stories.push(Story {
                    media: read_opt_str(&mut input)?,
                    thumbnail: read_opt_str(&mut input)?,
                    is_video: read_bool(&mut input)?,
                    caption: read_str(&mut input)?,
                    date: read_str(&mut input)?,
                    color_index: read_i64(&mut input)?,
                });
            }
            input.is_empty().then(|| stories_page(title, about, &stories))
        }
        4 => {
            let title = read_str(&mut input)?;
            let count = usize::try_from(read_u32(&mut input)?).ok()?;
            if count > input.len() / 16 {
                return None;
            }
            let mut chats = Vec::with_capacity(count);
            for _ in 0..count {
                chats.push(ChatEntry {
                    color_index: read_i64(&mut input)?,
                    initials: read_str(&mut input)?,
                    title: read_str(&mut input)?,
                    subtitle: read_opt_str(&mut input)?,
                    href: read_str(&mut input)?,
                    photo: read_opt_str(&mut input)?,
                });
            }
            input.is_empty().then(|| chats_page(title, &chats))
        }
        _ => None,
    })
}

fn read_unit(rest: &mut &[u8]) -> Option<LengthUnit> {
    match read_u8(rest)? {
        0 => Some(LengthUnit::Bytes),
        1 => Some(LengthUnit::DecomposedUtf16),
        2 => Some(LengthUnit::Windows),
        _ => None,
    }
}

fn run_download_name(op: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    match op {
        4 => {
            let windows = read_bool(&mut input)?;
            let raw = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let mut out = Vec::new();
            match prepare_download_name(raw, windows) {
                PreparedDownloadName::Invalid => out.push(0),
                PreparedDownloadName::Ready { stem, suffix } => {
                    out.push(1);
                    push_str(&mut out, &stem)?;
                    push_str(&mut out, &suffix)?;
                }
                PreparedDownloadName::NeedsFallback { stem } => {
                    out.push(2);
                    push_str(&mut out, &stem)?;
                }
            }
            Some(out)
        }
        5 => {
            let windows = read_bool(&mut input)?;
            let stem = read_str(&mut input)?;
            let fallback = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let (stem, suffix) = finish_download_name(stem, fallback, windows)?;
            let mut out = Vec::new();
            push_str(&mut out, &stem)?;
            push_str(&mut out, &suffix)?;
            Some(out)
        }
        6 => {
            let windows = read_bool(&mut input)?;
            let stem = read_str(&mut input)?;
            let suffix = read_str(&mut input)?;
            let index = read_u32(&mut input)?;
            let folder = read_opt_str(&mut input)?;
            input.is_empty().then(|| download_candidate(stem, suffix, windows, index, folder).into_bytes())
        }
        7 => {
            let suffix = std::str::from_utf8(input).ok()?;
            Some(neutral_suffix(suffix).as_bytes().to_vec())
        }
        8 => {
            let raw = std::str::from_utf8(input).ok()?;
            windows_component(raw).map(String::into_bytes)
        }
        9 => {
            let kind = read_u8(&mut input)?;
            let text = std::str::from_utf8(input).ok()?;
            let result = match kind {
                0 => is_windows_device_name(text),
                1 => is_document(text, false),
                2 => is_document(text, true),
                3 => is_risky_for_windows(text),
                4 => is_risky_for_linux(text),
                5 => is_risky_file_extension(text, SystemKind::Mac),
                6 => is_risky_file_extension(text, SystemKind::Linux),
                7 => is_risky_file_extension(text, SystemKind::Windows),
                8 => can_open_risky_extension(text),
                9 => is_danger_auto_download_extension(text, SystemKind::Mac),
                10 => is_danger_auto_download_extension(text, SystemKind::Linux),
                11 => is_danger_auto_download_extension(text, SystemKind::Windows),
                12 => is_document(text, cfg!(target_os = "windows")),
                13 => is_risky_for_system(text, SystemKind::current()),
                14 => is_risky_file_extension(text, SystemKind::current()),
                _ => return None,
            };
            Some(vec![u8::from(result)])
        }
        10 => {
            let flags = read_u8(&mut input)?;
            let raw_name = read_str(&mut input)?;
            let mime_ext = read_str(&mut input)?;
            let date_name = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let verdict = saved_file_verdict(
                (!raw_name.is_empty()).then_some(raw_name),
                (!mime_ext.is_empty()).then_some(mime_ext),
                date_name,
                (flags & 1) != 0,
                (flags & 2) != 0,
                SystemKind::current(),
            );
            let mut out = Vec::new();
            out.push(
                u8::from(verdict.needs_preview_warning)
                    | (u8::from(verdict.can_open_in_lockdown) << 1)
                    | (u8::from(verdict.is_danger_auto_download) << 2),
            );
            push_str(&mut out, &verdict.saved_name)?;
            push_str(&mut out, &verdict.save_panel_extension)?;
            Some(out)
        }
        11 => {
            let step = read_u8(&mut input)?;
            let windows = cfg!(target_os = "windows");
            match step {
                0 => {
                    let folder = read_str(&mut input)?;
                    let standard = read_str(&mut input)?;
                    let home = read_str(&mut input)?;
                    if !input.is_empty() {
                        return None;
                    }
                    let Some((is_standard, parents)) = restore_folder_parents(folder, standard, home, windows) else {
                        return Some(vec![0]);
                    };
                    let mut out = Vec::new();
                    out.push(1);
                    out.push(u8::from(is_standard));
                    out.extend_from_slice(&u32::try_from(parents.len()).ok()?.to_le_bytes());
                    for parent in &parents {
                        push_str(&mut out, parent)?;
                    }
                    Some(out)
                }
                1 => {
                    let path = read_str(&mut input)?;
                    let prefix = read_str(&mut input)?;
                    input.is_empty().then(|| vec![u8::from(path_starts_with(path, prefix, windows))])
                }
                2 => {
                    let value = read_f64(&mut input)?;
                    input.is_empty().then(|| clamp_downloaded_timestamp(value).to_le_bytes().to_vec())
                }
                _ => None,
            }
        }
        12 => {
            let flags = read_u8(&mut input)?;
            let peer_kind = read_u8(&mut input)?;
            let media_kind = read_u8(&mut input)?;
            let photo_flags = read_u8(&mut input)?;
            let video_flags = read_u8(&mut input)?;
            let files_flags = read_u8(&mut input)?;
            let file_size = read_i64(&mut input)?;
            let video_limit = read_i64(&mut input)?;
            let files_limit = read_i64(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let allowed = auto_download_allowed(
                AutoDownloadRule {
                    enabled: (flags & 1) != 0,
                    lockdown_restricts: (flags & 2) != 0,
                    trusts_image: (flags & 4) != 0,
                    peer_kind,
                    media_kind,
                    is_local_file: (flags & 8) != 0,
                    file_size,
                    photo_flags,
                    video_flags,
                    files_flags,
                    video_limit,
                    files_limit,
                },
                (flags & 16) != 0,
            );
            Some(vec![u8::from(allowed)])
        }
        _ => None,
    }
}

pub fn run_name(op: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if op >= 4 {
            return run_download_name(op, input);
        }
        let is_folder = read_bool(&mut input)?;
        let name = read_str(&mut input)?;
        let prefix = read_str(&mut input)?;
        let default_ext = read_str(&mut input)?;
        let export = if is_folder {
            ExportName::folder(name, prefix)
        } else {
            ExportName::file(name, prefix, default_ext)
        };
        match op {
            0 => {
                let unit = read_unit(&mut input)?;
                let suffix = read_str(&mut input)?;
                input.is_empty().then(|| export.component(unit, suffix).into_bytes())
            }
            1 => input.is_empty().then(|| vec![u8::from(export.fits_everywhere())]),
            2 => {
                let unit = read_unit(&mut input)?;
                let suffix = read_str(&mut input)?;
                input.is_empty().then(|| export.neutral().component(unit, suffix).into_bytes())
            }
            3 => {
                let unit = read_unit(&mut input)?;
                let start = read_u32(&mut input)?;
                let count = read_u32(&mut input)?;
                if !input.is_empty() || start == 0 || count > 4096 {
                    return None;
                }
                let mut out = Vec::new();
                out.extend_from_slice(&count.to_le_bytes());
                let mut names = export.names(unit);
                for offset in 0..count {
                    let attempt = start.checked_add(offset)?;
                    let candidate = if attempt == 1 {
                        names.component("")
                    } else {
                        names.component(&format!("_{attempt}"))
                    };
                    push_str(&mut out, &candidate)?;
                }
                Some(out)
            }
            _ => None,
        }
    })
}

fn read_nodes<'a>(rest: &mut &'a [u8]) -> Option<Vec<Node<'a>>> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() {
        return None;
    }
    let mut nodes = Vec::with_capacity(count);
    for _ in 0..count {
        let node = match read_u8(rest)? {
            0 => Node::Null,
            1 => Node::Bool(false),
            2 => Node::Bool(true),
            3 => Node::Integer(read_i64(rest)?),
            4 => Node::Number(read_f64(rest)?),
            5 => Node::Text(read_str(rest)?),
            6 => Node::List(usize::try_from(read_u32(rest)?).ok()?),
            7 => Node::Object(usize::try_from(read_u32(rest)?).ok()?),
            _ => return None,
        };
        nodes.push(node);
    }
    Some(nodes)
}

pub fn json_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let about = std::str::from_utf8(input).ok()?;
            Some(Mutex::new(JsonText::new(about)))
        },
    )
}

pub fn json_step(handle: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let cell = find::<Mutex<JsonText>>(handle)?;
        let mut json = cell.lock().ok()?;
        let op = read_u8(&mut input)?;
        match op {
            0 => {
                if !input.is_empty() {
                    return None;
                }
            }
            1 => {
                let name = read_str(&mut input)?;
                let nodes = read_nodes(&mut input)?;
                if !input.is_empty() {
                    return None;
                }
                json.section(name, &nodes);
            }
            2 => {
                let about = read_str(&mut input)?;
                if !input.is_empty() {
                    return None;
                }
                json.begin_chats(about);
            }
            3 => {
                let name = read_str(&mut input)?;
                let kind = read_str(&mut input)?;
                let id = read_i64(&mut input)?;
                if !input.is_empty() {
                    return None;
                }
                json.begin_chat(name, kind, id);
            }
            4 => {
                let nodes = read_nodes(&mut input)?;
                if !input.is_empty() {
                    return None;
                }
                json.message(&nodes);
            }
            5 => {
                let count = usize::try_from(read_u32(&mut input)?).ok()?;
                if count > input.len() / 4 {
                    return None;
                }
                let mut batch = Vec::with_capacity(count);
                for _ in 0..count {
                    batch.push(read_nodes(&mut input)?);
                }
                if !input.is_empty() {
                    return None;
                }
                let slices: Vec<&[Node<'_>]> = batch.iter().map(Vec::as_slice).collect();
                json.messages(&slices);
            }
            6 => {
                if !input.is_empty() {
                    return None;
                }
                json.end_chat();
            }
            7 => {
                if !input.is_empty() {
                    return None;
                }
                json.end_chats();
            }
            8 => {
                if !input.is_empty() {
                    return None;
                }
                json.finish();
            }
            9 => json.packed_message(input)?,
            _ => return None,
        }
        let out = json.bytes().to_vec();
        json.clear();
        Some(out)
    })
}

pub fn run_chat(op: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    if op == 9 {
        return keep(|_| 0, || Some(Mutex::new(ChatStream::open(input)?)));
    }
    bytes(|| match op {
        10 => {
            let (handle, rest) = input.split_first_chunk::<8>()?;
            let cell = find::<Mutex<ChatStream>>(u64::from_le_bytes(*handle))?;
            let mut stream = cell.lock().ok()?;
            stream.step(rest)
        }
        0 => {
            let title = read_str(&mut input)?;
            let avatar = read_opt_str(&mut input)?;
            let color = read_i64(&mut input)?;
            let initials = read_str(&mut input)?;
            let subtitle = read_opt_str(&mut input)?;
            input.is_empty().then(|| chat_header(title, avatar, color, initials, subtitle))
        }
        1 => {
            let id = if read_bool(&mut input)? { Some(read_i32(&mut input)?) } else { None };
            let html = read_str(&mut input)?;
            input.is_empty().then(|| chat_service(id, html))
        }
        2 => {
            let page = u64::from(read_u32(&mut input)?);
            let joined = read_bool(&mut input)?;
            chat_message(input, page, joined)
        }
        3 => {
            let page = u64::from(read_u32(&mut input)?);
            let next = read_bool(&mut input)?;
            input.is_empty().then(|| chat_footer(page, next))
        }
        4 => chat_media(input),
        5 => single_message_html(input),
        6 => single_message_runs(input),
        7 => {
            let (html, text) = single_rich_body(input)?;
            let mut out = Vec::with_capacity(8 + html.len() + text.len());
            push_str(&mut out, &html)?;
            push_str(&mut out, &text)?;
            Some(out)
        }
        8 => Some(vec![u8::from(is_allowed_href(std::str::from_utf8(input).ok()?))]),
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    fn handle_of(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn escape_name_json_and_chat_borders_work() {
        assert_eq!(bytes_of(escape_text(1, b"a&b\r\nc")), Some(b"a&amp;b<br>c".to_vec()));
        assert_eq!(bytes_of(run_chat(8, b"https://t.me/a")), Some(vec![1]));
        assert_eq!(bytes_of(run_chat(8, b"javascript:1")), Some(vec![0]));
        let handle = handle_of(json_open(0, b"demo")).unwrap();
        let start = bytes_of(json_step(handle, &[0])).unwrap();
        assert_eq!(start, b"{\n\"about\": \"demo\"");
        let end = bytes_of(json_step(handle, &[8])).unwrap();
        assert_eq!(end, b"\n}\n");
        let mut req = vec![0];
        push_str(&mut req, "a.tar.gz").unwrap();
        let prep = bytes_of(run_name(4, &req)).unwrap();
        assert_eq!(prep[0], 1);
        assert_eq!(bytes_of(run_name(7, b".pdf")), Some(b".pdf".to_vec()));
        assert_eq!(bytes_of(run_name(8, b"CON.txt")), Some(b"_CON.txt".to_vec()));
        assert_eq!(bytes_of(run_name(8, b"   ")), None);
        assert_eq!(bytes_of(run_name(9, b"\x00CON.txt")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x01a//b.pdf")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x03hta")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x04snap")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x05command")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x08html")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\x09osx")), Some(vec![1]));
        assert_eq!(bytes_of(run_name(9, b"\xffx")), None);
        assert_eq!(bytes_of(run_name(99, b"")), None);
    }
}
