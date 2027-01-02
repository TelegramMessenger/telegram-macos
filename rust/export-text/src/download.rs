use crate::name::{clusters, is_bidi_control, is_device, last_dot};
use telegram_characters::{joins_the_last, joins_the_next};

const COMPONENT_LIMIT: isize = 255;
const WINDOWS_PATH_LIMIT: isize = 259;
const SHORTEST_STEM: isize = 16;
const LAST_INDEX: u32 = 9999;

const DOCUMENT_EXTENSIONS: &[&str] = &["docx", "epub", "odp", "ods", "odt", "pdf", "pptx", "txt", "xlsx"];

const LOCKDOWN_OPEN_EXTENSIONS: &[&str] = &["htm", "html", "shtml", "xhtm", "xhtml"];

const DANGER_AUTO_DOWNLOAD_EXTENSIONS: &[&str] = &[
    "action", "app", "bin", "caction", "command", "csh", "mpkg", "osx", "pkg", "terminal", "url", "webarchive",
    "workflow", "xhtm",
];

const PREVIEW_WARNING_EXTENSIONS: &[&str] = &[
    "7z", "action", "alias", "apk", "app", "appex", "appimage", "applescript", "bash", "bat", "bin", "bundle", "bz2",
    "caction", "class", "cmd", "com", "command", "conf", "cpgz", "cpio", "csh", "deb", "desktop", "dmg", "docm", "dylib", "exe",
    "fileloc", "fish", "framework", "gz", "htm", "html", "img", "inetloc", "ini", "ipa", "iso", "jar", "js", "jse",
    "kext", "ksh", "lnk", "lua", "lz", "lzma", "md", "mdimporter", "mhtml", "mjs", "mobileconfig", "mpkg", "msi",
    "osax", "osx", "out", "php", "pkg", "pl", "plist", "plugin", "pm", "pptm", "prefpane", "ps1", "psm1", "py", "pyc", "pyw",
    "pyz", "pyzw", "qlgenerator", "rar", "rb", "rpm", "run", "saver", "scpt", "scptd", "scr", "sh", "shtml", "so",
    "sparseimage", "svg", "tar", "tbz", "tcl", "tcsh", "terminal", "tgz", "tool", "txz", "url", "vbe", "vbs",
    "webarchive", "webloc", "workflow", "wsf", "xhtm", "xhtml", "xip", "xlsm", "xpc", "xz", "zip", "zsh", "zst",
];

const RISKY_FOR_LINUX: &[&str] = &[
    "elf", "flatpak", "flatpakref", "flatpakrepo", "jnlp", "kdelnk", "pet", "pup", "service", "shar", "slp", "snap",
    "ymp",
];

const RISKY_FOR_WINDOWS: &[&str] = &[
    "ad", "ade", "adp", "ahk", "app", "appcontent-ms", "appinstaller", "application", "appref-ms", "appx",
    "appxbundle", "asa", "asp", "aspx", "asx", "bas", "bat", "bgi", "cab", "cdx", "cdxml", "cer", "cfg", "cgi", "chi",
    "chm", "cmd", "cnt", "com", "cpl", "crt", "csh", "der", "deskthemepack", "diagcab", "diagcfg", "diagpkg", "dll",
    "drv", "eml", "exe", "fon", "fxp", "gadget", "grp", "hlp", "hpj", "hta", "htc", "htt", "img", "inf", "ins", "inx",
    "iso", "isp", "isu", "its", "jar", "jnlp", "job", "js", "jse", "jsp", "key", "ksh", "lexe", "library-ms", "lnk",
    "local", "mad", "maf", "mag", "mam", "manifest", "maq", "mar", "mas", "mat", "mau", "mav", "maw", "mcf", "mda",
    "mdb", "mde", "mdt", "mdw", "mdz", "mht", "mhtml", "mmc", "mof", "msc", "msg", "msh", "msh1", "msh1xml", "msh2",
    "msh2xml", "mshxml", "msi", "msix", "msixbundle", "msp", "mst", "msu", "ocx", "ops", "osd", "osdx", "paf", "pcd",
    "phar", "php-s", "php3", "php4", "php5", "php7", "phps", "pht", "phtml", "pif", "pl", "plg", "pod", "ppkg", "prf",
    "prg", "printerexport", "ps1", "ps1xml", "ps2", "ps2xml", "psc1", "psc2", "psd1", "psdm1", "psm1", "pssc", "pst",
    "py", "py3", "pyc", "pyd", "pyi", "pyo", "pyw", "pyz", "pyzw", "rdp", "reg", "rgs", "scf", "scr", "sct",
    "search-ms", "searchconnector-ms", "settingcontent-ms", "shb", "shs", "slk", "swf", "sys", "t", "theme",
    "themepack", "tmp", "u3p", "udl", "url", "vb", "vbe", "vbp", "vbs", "vbscript", "vdx", "vhd", "vhdx", "vsd", "vsdm",
    "vsdx", "vsmacros", "vss", "vssm", "vssx", "vst", "vstm", "vsto", "vstx", "vsw", "vsx", "vtx", "webpnp", "website",
    "wlua", "ws", "wsb", "wsc", "wsf", "wsh", "xbap", "xll", "xlsb", "xnk", "xs",
];

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SystemKind {
    Mac,
    Linux,
    Windows,
}

impl SystemKind {
    pub fn current() -> Self {
        if cfg!(target_os = "windows") {
            Self::Windows
        } else if cfg!(any(target_os = "linux", target_os = "android")) {
            Self::Linux
        } else {
            Self::Mac
        }
    }

    pub fn from_code(code: u8) -> Option<Self> {
        match code {
            0 => Some(Self::Mac),
            1 => Some(Self::Linux),
            2 => Some(Self::Windows),
            _ => None,
        }
    }

    pub fn is_windows(self) -> bool {
        self == Self::Windows
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum PreparedDownloadName {
    Invalid,
    Ready { stem: String, suffix: String },
    NeedsFallback { stem: String },
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SavedFileVerdict {
    pub saved_name: String,
    pub saved_extension: String,
    pub save_panel_extension: String,
    pub needs_preview_warning: bool,
    pub can_open_in_lockdown: bool,
    pub is_danger_auto_download: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct AutoDownloadRule {
    pub enabled: bool,
    pub lockdown_restricts: bool,
    pub trusts_image: bool,
    pub peer_kind: u8,
    pub media_kind: u8,
    pub is_local_file: bool,
    pub file_size: i64,
    pub photo_flags: u8,
    pub video_flags: u8,
    pub files_flags: u8,
    pub video_limit: i64,
    pub files_limit: i64,
}

fn is_illegal_scalar(character: char) -> bool {
    matches!(character, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*')
}

fn ends_with_cluster(text: &str, bytes: &[u8]) -> bool {
    let Some(&last) = text.as_bytes().last() else {
        return false;
    };
    bytes.contains(&last) && !text[..text.len() - 1].ends_with(joins_the_next)
}

fn units(windows: bool, text: &str) -> isize {
    if windows { text.encode_utf16().count() as isize } else { text.len() as isize }
}

pub fn windows_component(raw: &str) -> Option<String> {
    let is_refused = |character: char| {
        (character as u32) < 32
            || (character as u32) == 127
            || is_illegal_scalar(character)
            || is_bidi_control(character)
    };
    let mut cleaned = String::with_capacity(raw.len() + 1);
    for cluster in clusters(raw) {
        cleaned.push_str(if cluster.chars().any(is_refused) { "_" } else { cluster });
    }
    while ends_with_cluster(&cleaned, b" .") {
        cleaned.pop();
    }
    if cleaned.is_empty() {
        return None;
    }
    if is_device(&cleaned) {
        cleaned.insert(0, '_');
    }
    Some(cleaned)
}

fn fits_limit(suffix: &str, windows: bool) -> bool {
    let reserve = format!("_ ({LAST_INDEX})");
    units(windows, suffix) + units(windows, &reserve) <= COMPONENT_LIMIT
}

pub fn prepare_download_name(raw: &str, windows: bool) -> PreparedDownloadName {
    let mut name = String::with_capacity(raw.len());
    for scalar in raw.chars() {
        let bad = scalar == '/'
            || scalar == '\0'
            || is_bidi_control(scalar)
            || (name.is_empty() && (scalar == '.' || joins_the_last(scalar)));
        name.push(if bad { '_' } else { scalar });
    }
    if windows {
        name = windows_component(&name).unwrap_or_else(|| "_".into());
    }
    if ends_with_cluster(&name, b".") {
        name.pop();
    }
    if name.is_empty() {
        name.push('_');
    }
    if let Some(dot) = last_dot(&name).filter(|&dot| dot > 0) {
        let stem = name[..dot].to_owned();
        let suffix = name[dot..].to_owned();
        if fits_limit(&suffix, windows) {
            PreparedDownloadName::Ready { stem, suffix }
        } else {
            PreparedDownloadName::Invalid
        }
    } else {
        PreparedDownloadName::NeedsFallback { stem: name }
    }
}

pub fn finish_download_name(stem: &str, fallback_extension: &str, windows: bool) -> Option<(String, String)> {
    if fallback_extension.chars().any(|c| is_illegal_scalar(c) || (c as u32) < 32 || is_bidi_control(c))
        || ends_with_cluster(fallback_extension, b". ")
    {
        return None;
    }
    let suffix = if fallback_extension.is_empty() { String::new() } else { format!(".{fallback_extension}") };
    fits_limit(&suffix, windows).then(|| (stem.to_owned(), suffix))
}

pub fn resolve_download_name(raw: &str, fallback_extension: Option<&str>, windows: bool) -> Option<(String, String)> {
    match prepare_download_name(raw, windows) {
        PreparedDownloadName::Invalid => None,
        PreparedDownloadName::Ready { stem, suffix } => Some((stem, suffix)),
        PreparedDownloadName::NeedsFallback { stem } => {
            finish_download_name(&stem, fallback_extension.unwrap_or(""), windows)
        }
    }
}

pub fn is_plain_extension(extension: &str) -> bool {
    extension.len() <= 32 && extension.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
}

pub fn neutral_suffix(suffix: &str) -> &str {
    match suffix.strip_prefix('.') {
        Some(ext) if is_plain_extension(ext) => suffix,
        _ => "",
    }
}

pub fn download_candidate(stem: &str, suffix: &str, windows: bool, index: u32, folder: Option<&str>) -> String {
    let ending = if index == 0 { suffix.to_owned() } else { format!(" ({index}){suffix}") };
    let mut remaining = COMPONENT_LIMIT - units(windows, &ending);
    if windows
        && let Some(folder) = folder
    {
        let room = WINDOWS_PATH_LIMIT - (units(true, folder) + 1 + units(true, &ending));
        if room >= SHORTEST_STEM {
            remaining = remaining.min(room);
        }
    }
    let mut prefix_len = 0;
    for cluster in clusters(stem) {
        remaining -= units(windows, cluster);
        if remaining < 0 {
            break;
        }
        prefix_len += cluster.len();
    }
    let prefix = &stem[..prefix_len];
    let mut name = String::with_capacity(prefix.len().max(1) + ending.len());
    name.push_str(if prefix.is_empty() { "_" } else { prefix });
    name.push_str(&ending);
    if windows {
        name = windows_component(&name).unwrap_or_else(|| "_".into());
        if units(true, &name) > COMPONENT_LIMIT {
            return format!("_{ending}");
        }
    }
    name
}

pub fn path_extension(path: &str, windows: bool) -> &str {
    let is_sep = |b: u8| b == b'/' || (windows && b == b'\\');
    let bytes = path.as_bytes();
    let mut end = bytes.len();
    while end > 0 && is_sep(bytes[end - 1]) {
        end -= 1;
    }
    let trimmed = &path[..end];
    let leaf = match trimmed.as_bytes().iter().rposition(|&b| is_sep(b)) {
        Some(pos) => &trimmed[pos + 1..],
        None => trimmed,
    };
    let Some(dot) = leaf.rfind('.') else {
        return "";
    };
    if !leaf[..dot].bytes().any(|b| b != b'.') {
        return "";
    }
    let ext = &leaf[dot + 1..];
    if ext.is_empty() || ext.contains(|c| c == ' ' || is_bidi_control(c)) { "" } else { ext }
}

pub fn is_document(name: &str, windows: bool) -> bool {
    let mut end = name.len();
    while ends_with_cluster(&name[..end], b". ") {
        end -= 1;
    }
    let trimmed = &name[..end];
    if trimmed.chars().any(is_bidi_control) {
        return false;
    }
    let ext = path_extension(trimmed, windows).to_lowercase();
    DOCUMENT_EXTENSIONS.binary_search(&ext.as_str()).is_ok()
}

pub fn is_risky_for_windows(extension: &str) -> bool {
    let lower = extension.to_lowercase();
    RISKY_FOR_WINDOWS.binary_search(&lower.as_str()).is_ok()
}

pub fn is_risky_for_linux(extension: &str) -> bool {
    let lower = extension.to_lowercase();
    RISKY_FOR_LINUX.binary_search(&lower.as_str()).is_ok()
}

pub fn is_risky_for_system(extension: &str, system: SystemKind) -> bool {
    match system {
        SystemKind::Mac => false,
        SystemKind::Linux => is_risky_for_linux(extension),
        SystemKind::Windows => is_risky_for_windows(extension),
    }
}

pub fn is_preview_warning_extension(extension: &str) -> bool {
    let lower = extension.to_lowercase();
    PREVIEW_WARNING_EXTENSIONS.binary_search(&lower.as_str()).is_ok()
}

pub fn is_risky_file_extension(extension: &str, system: SystemKind) -> bool {
    is_preview_warning_extension(extension) || is_risky_for_system(extension, system)
}

pub fn is_danger_auto_download_extension(extension: &str, system: SystemKind) -> bool {
    let lower = extension.to_lowercase();
    DANGER_AUTO_DOWNLOAD_EXTENSIONS.binary_search(&lower.as_str()).is_ok() || is_risky_for_system(extension, system)
}

pub fn can_open_risky_extension(extension: &str) -> bool {
    let lower = extension.to_lowercase();
    LOCKDOWN_OPEN_EXTENSIONS.binary_search(&lower.as_str()).is_ok()
}

pub fn saved_file_verdict(
    raw_name: Option<&str>,
    mime_ext: Option<&str>,
    date_name: &str,
    has_mime_types: bool,
    lockdown_risky_not_allow: bool,
    system: SystemKind,
) -> SavedFileVerdict {
    let windows = system.is_windows();
    let saved_name = match raw_name {
        Some(name) if !name.is_empty() => name.to_owned(),
        _ => format!("{date_name}.{}", mime_ext.unwrap_or("file")),
    };
    let disk_name = resolve_download_name(&saved_name, mime_ext, windows)
        .map(|(stem, suffix)| download_candidate(&stem, &suffix, windows, 0, None))
        .unwrap_or_default();
    let prefixed = format!("_{disk_name}");
    let saved_extension = path_extension(prefixed.trim_end_matches(|c: char| c.is_whitespace() || c == '\u{200b}'), windows).to_lowercase();
    let save_panel_extension = match raw_name.map(|name| path_extension(name, windows)).filter(|ext| !ext.is_empty()) {
        Some(ext) => ext.to_owned(),
        None => mime_ext.unwrap_or("file").to_owned(),
    };
    let lower_raw = raw_name.unwrap_or("").to_lowercase();
    let has_warning_suffix = PREVIEW_WARNING_EXTENSIONS.iter().any(|ext| {
        lower_raw.len() > ext.len()
            && lower_raw.ends_with(ext)
            && lower_raw.as_bytes()[lower_raw.len() - ext.len() - 1] == b'.'
    });
    let needs_preview_warning = if is_risky_file_extension(&saved_extension, system) || has_warning_suffix {
        true
    } else if !path_extension(&lower_raw, windows).is_empty() && !lockdown_risky_not_allow {
        false
    } else {
        mime_ext.map_or(!has_mime_types, |ext| is_risky_file_extension(ext, system))
    };
    let can_open_in_lockdown = can_open_risky_extension(&saved_extension);
    let is_danger_auto_download = is_danger_auto_download_extension(&saved_extension, system);
    SavedFileVerdict {
        saved_name,
        saved_extension,
        save_panel_extension,
        needs_preview_warning,
        can_open_in_lockdown,
        is_danger_auto_download,
    }
}

pub fn auto_download_allowed(rule: AutoDownloadRule, file_is_danger: bool) -> bool {
    if !rule.enabled {
        return false;
    }
    if rule.lockdown_restricts && !rule.trusts_image {
        return false;
    }
    let ability = |flags: u8| match rule.peer_kind {
        1 => (flags & 2) != 0,
        2 => (flags & 4) != 0,
        _ => (flags & 1) != 0,
    };
    match rule.media_kind {
        1 => ability(rule.photo_flags),
        2 | 3 | 4 => {
            if rule.is_local_file || file_is_danger {
                return false;
            }
            match rule.media_kind {
                2 => ability(rule.video_flags) && rule.file_size <= rule.video_limit,
                3 => rule.file_size <= 1024 * 1024,
                _ => ability(rule.files_flags) && rule.file_size <= rule.files_limit,
            }
        }
        _ => false,
    }
}

fn normalized_components(path: &str, windows: bool) -> Vec<String> {
    let mut parts = Vec::new();
    let norm = if windows { path.replace('\\', "/") } else { path.to_owned() };
    let mut rest = norm.as_str();
    if windows {
        let bytes = rest.as_bytes();
        if bytes.len() >= 2 && bytes[1] == b':' {
            parts.push(rest[..2].to_lowercase());
            rest = &rest[2..];
            if rest.starts_with('/') {
                parts.push("/".into());
                rest = rest.trim_start_matches('/');
            }
        } else if rest.starts_with('/') {
            parts.push("/".into());
            rest = rest.trim_start_matches('/');
        }
    } else if rest.starts_with('/') {
        parts.push("/".into());
        rest = rest.trim_start_matches('/');
    }
    for segment in rest.split('/') {
        if segment.is_empty() || segment == "." {
            continue;
        }
        parts.push(if windows { segment.to_lowercase() } else { segment.to_owned() });
    }
    parts
}

fn parent_path(path: &str, windows: bool) -> String {
    let is_sep = |b: u8| b == b'/' || (windows && b == b'\\');
    let bytes = path.as_bytes();
    let mut end = bytes.len();
    while end > 1 && is_sep(bytes[end - 1]) {
        if windows && end == 3 && bytes[1] == b':' {
            break;
        }
        end -= 1;
    }
    let trimmed = &path[..end];
    match trimmed.as_bytes().iter().rposition(|&b| is_sep(b)) {
        Some(0) => trimmed[..1].to_owned(),
        Some(pos) if windows && pos == 2 && bytes[1] == b':' => trimmed[..3].to_owned(),
        Some(pos) => {
            let mut cut = pos;
            while cut > 1 && is_sep(bytes[cut - 1]) {
                if windows && cut == 3 && bytes[1] == b':' {
                    break;
                }
                cut -= 1;
            }
            trimmed[..cut].to_owned()
        }
        None => String::new(),
    }
}

pub fn restore_folder_parents(folder: &str, standard: &str, home: &str, windows: bool) -> Option<(bool, Vec<String>)> {
    if folder.is_empty() || home.is_empty() {
        return None;
    }
    let names = normalized_components(folder, windows);
    if names.iter().any(|part| part == "..") {
        return None;
    }
    let is_standard = names == normalized_components(standard, windows);
    let mut parents = Vec::new();
    let mut current = parent_path(folder, windows);
    if current.is_empty() {
        return Some((is_standard, parents));
    }
    parents.push(current.clone());
    if is_standard {
        loop {
            let next = parent_path(&current, windows);
            if next.is_empty() || next == current {
                break;
            }
            parents.push(next.clone());
            current = next;
        }
    }
    Some((is_standard, parents))
}

pub fn path_starts_with(path: &str, prefix: &str, windows: bool) -> bool {
    let path_parts = normalized_components(path, windows);
    let prefix_parts = normalized_components(prefix, windows);
    !prefix_parts.is_empty() && path_parts.starts_with(&prefix_parts)
}

pub fn clamp_downloaded_timestamp(value: f64) -> i32 {
    if value.is_finite() { value.clamp(f64::from(i32::MIN), f64::from(i32::MAX)) as i32 } else { 0 }
}
