use telegram_export_text::{
    AutoDownloadRule, PreparedDownloadName, SystemKind, auto_download_allowed, can_open_risky_extension,
    clamp_downloaded_timestamp, download_candidate, finish_download_name, is_danger_auto_download_extension,
    is_document, is_plain_extension, is_preview_warning_extension, is_risky_file_extension, is_risky_for_linux,
    is_risky_for_system, is_risky_for_windows, is_windows_device_name, neutral_suffix, path_extension,
    path_starts_with, prepare_download_name, resolve_download_name, restore_folder_parents, saved_file_verdict,
    windows_component,
};

fn resolved(raw: &str, fallback: Option<&str>, windows: bool) -> Option<String> {
    resolve_download_name(raw, fallback, windows)
        .map(|(stem, suffix)| download_candidate(&stem, &suffix, windows, 0, None))
}

#[test]
fn preserves_final_extension_and_only_requests_fallback_when_needed() {
    assert_eq!(
        prepare_download_name("archive.tar.GZ", false),
        PreparedDownloadName::Ready { stem: "archive.tar".into(), suffix: ".GZ".into() }
    );
    assert_eq!(prepare_download_name("photo", false), PreparedDownloadName::NeedsFallback { stem: "photo".into() });
    assert_eq!(resolved("photo", Some("jpg"), false).as_deref(), Some("photo.jpg"));
    assert_eq!(resolved(".profile", None, false).as_deref(), Some("_profile"));
    assert_eq!(resolved("", Some("bin"), false).as_deref(), Some("_.bin"));
    assert_eq!(resolved("x", Some("../y"), false), None);
    assert_eq!(resolved(&format!("x.{}", "z".repeat(255)), None, false), None);
    assert_eq!(finish_download_name("x", "a.", false), None);
    assert_eq!(finish_download_name("x", "a ", false), None);
}

#[test]
fn windows_device_names_separators_and_bidi_controls() {
    for raw in ["CON.txt", "com¹.tar.gz", "lpt9 .png", "AUX", "CONOUT$"] {
        assert_eq!(resolved(raw, None, true).as_deref(), Some(format!("_{raw}").as_str()));
        assert!(is_windows_device_name(raw));
    }
    assert_eq!(resolved("a\\b:c*?.txt. ", None, true).as_deref(), Some("a_b_c__.txt"));
    assert_eq!(resolved("a\\b:c*?.txt", None, false).as_deref(), Some("a\\b:c*?.txt"));
    let bidi = [
        '\u{061C}', '\u{200E}', '\u{200F}', '\u{202A}', '\u{202B}', '\u{202C}', '\u{202D}', '\u{202E}', '\u{2066}',
        '\u{2067}', '\u{2068}', '\u{2069}',
    ];
    for windows in [false, true] {
        assert_eq!(resolved("photo_\u{202E}gnp.js", None, windows).as_deref(), Some("photo__gnp.js"));
        for scalar in bidi {
            let raw = format!("file_{scalar}gnp.js");
            assert_eq!(resolved(&raw, None, windows).as_deref(), Some("file__gnp.js"));
        }
        for unchanged in ["تقرير.pdf", "מסמך.pdf", "می\u{200C}خواهم.txt", "👨‍👩‍👧‍👦.png"] {
            assert_eq!(resolved(unchanged, None, windows).as_deref(), Some(unchanged));
        }
        assert_eq!(resolved("photo", Some("\u{202E}gnp"), windows), None);
    }
    assert_eq!(windows_component("photo_\u{202E}gnp.js").as_deref(), Some("photo__gnp.js"));
    assert_eq!(windows_component("CON\u{202E}.txt").as_deref(), Some("CON_.txt"));
    assert_eq!(windows_component("   ... "), None);
}

#[test]
fn leading_combining_marks_and_single_component_safety() {
    let name = resolved("../\u{301}a/b\0c", None, false).unwrap();
    assert!(!name.starts_with('.'));
    assert!(!name.contains('/'));
    assert!(!name.contains('\0'));
    for (raw, expected) in [("\u{301}report.pdf", "_report.pdf"), ("\u{93E}.txt", "_.txt"), ("\u{301}", "_")] {
        assert_eq!(resolved(raw, None, false).as_deref(), Some(expected));
    }
}

#[test]
fn numbering_limits_utf16_and_neutral_names() {
    let (stem, suffix) = resolve_download_name("a.tar.gz", None, false).unwrap();
    assert_eq!(download_candidate(&stem, &suffix, false, 0, None), "a.tar.gz");
    assert_eq!(download_candidate(&stem, &suffix, false, 1, None), "a.tar (1).gz");
    assert_eq!(download_candidate(&stem, &suffix, false, 2, None), "a.tar (2).gz");

    let waves = "🌊".repeat(80);
    let (stem, suffix) = resolve_download_name(&waves, Some("mp4"), false).unwrap();
    let tenth = download_candidate(&stem, &suffix, false, 10, None);
    let expected_waves = (255 - " (10).mp4".len()) / "🌊".len();
    assert_eq!(tenth, format!("{} (10).mp4", "🌊".repeat(expected_waves)));
    assert!(tenth.len() <= 255);

    let cyr = "о".repeat(200);
    assert_eq!(resolved(&format!("{cyr}.pdf"), None, true).as_deref(), Some(format!("{cyr}.pdf").as_str()));
    assert_eq!(
        resolved(&format!("{cyr}.pdf"), None, false).as_deref(),
        Some(format!("{}.pdf", "о".repeat(125)).as_str())
    );
    let (stem, suffix) = resolve_download_name(&"🌊".repeat(200), Some("mp4"), true).unwrap();
    assert_eq!(download_candidate(&stem, &suffix, true, 0, None), format!("{}.mp4", "🌊".repeat(125)));

    let (stem, suffix) = resolve_download_name(&format!("{}.pdf", "a".repeat(240)), None, true).unwrap();
    let folder = "C:/Users/me/Downloads";
    let first = download_candidate(&stem, &suffix, true, 0, Some(folder));
    let second = download_candidate(&stem, &suffix, true, 1, Some(folder));
    assert_eq!(format!("{folder}/{first}").encode_utf16().count(), 259);
    assert_eq!(format!("{folder}/{second}").encode_utf16().count(), 259);
    assert!(second.ends_with("a (1).pdf"));
    let deep = format!("C:/{}", "d".repeat(250));
    assert_eq!(
        download_candidate(&stem, &suffix, true, 0, Some(&deep)),
        download_candidate(&stem, &suffix, true, 0, None)
    );

    for (raw, expected) in [
        ("report\u{378}.PDF", "file.PDF"),
        ("report.p\u{378}df", "file"),
        ("a.library-ms", "file.library-ms"),
        ("run.command ", "file"),
        ("a.b c", "file"),
        (&format!("a.{}", "x".repeat(40)), "file"),
        ("report", "file"),
    ] {
        let (_, suffix) = resolve_download_name(raw, None, false).unwrap();
        let neutral = format!("file{}", neutral_suffix(&suffix));
        assert_eq!(neutral, expected, "{raw:?}");
    }
    assert!(is_plain_extension("library-ms"));
    assert!(!is_plain_extension("a b"));
}

#[test]
fn risky_extensions_documents_and_preview_warnings() {
    for raw in [
        "invoice.pif", "photo.jpg.HTA", "report.msc. ", "key.reg.", "a\u{202E}fdp.cpl", "x.settingcontent-ms",
        "setup.exe", "b.appref-ms", "c.diagcab", "macro.ahk", "book.XLSB", "drawing.vsdm", "table.slk", "a.job",
    ] {
        let saved = resolved(raw, None, true).unwrap();
        assert!(is_risky_for_windows(path_extension(&saved, true)), "{raw:?}");
    }
    for raw in [
        "notes", "a.pdf", "a.docx", "a.xlsx", "a.pptx", "a.txt", "a.csv", "a.JPG", "a.heic", "a.mp4", "a.ogg",
        "a.zip", "a.epub", "exe",
    ] {
        let saved = resolved(raw, None, true).unwrap();
        assert!(!is_risky_for_windows(path_extension(&saved, true)), "{raw:?}");
    }
    for ext in ["flatpakref", "SNAP", "ymp", "shar", "pet"] {
        assert!(is_risky_for_linux(ext));
    }
    for ext in ["", "pdf", "txt", "odt"] {
        assert!(!is_risky_for_linux(ext));
    }
    assert!(is_risky_for_system("hta", SystemKind::Windows));
    assert!(!is_risky_for_system("snap", SystemKind::Windows));
    assert!(is_risky_for_system("snap", SystemKind::Linux));
    assert!(!is_risky_for_system("hta", SystemKind::Linux));
    assert!(!is_risky_for_system("hta", SystemKind::Mac));
    assert!(!is_risky_for_system("snap", SystemKind::Mac));

    for windows in [false, true] {
        for name in ["a//é.pdf", "a//é.pdf...", "dir///тест.txt", "report.PDF", "notes.txt "] {
            assert!(is_document(name, windows), "{name:?}");
        }
        for name in ["a//é", "a//é.exe", "a//\u{202E}b.pdf"] {
            assert!(!is_document(name, windows), "{name:?}");
        }
    }

    assert!(is_preview_warning_extension("command"));
    assert!(is_risky_file_extension("sh", SystemKind::Mac));
    assert!(is_danger_auto_download_extension("osx", SystemKind::Mac));
    assert!(is_danger_auto_download_extension("caction", SystemKind::Mac));
    assert!(can_open_risky_extension("html"));
    assert!(!can_open_risky_extension("command"));

    let tricky = [
        "run.command.", "page.html.", " .command.", "run.command ", "run.command\n", "run.command .",
        "folder/run.command/", "run.command/ ",
        &format!("{}.command {}", "a".repeat(112), "x".repeat(100)),
    ];
    for name in tricky {
        let verdict = saved_file_verdict(Some(name), None, "2027-01-01 00.00.00", true, true, SystemKind::Mac);
        let saved = resolved(name, None, false).unwrap();
        let disk_ext = path_extension(&saved, false).to_lowercase();
        if is_risky_file_extension(&disk_ext, SystemKind::Mac) {
            assert!(verdict.needs_preview_warning, "{name:?}");
        }
    }
    assert!(saved_file_verdict(Some("page.html."), None, "d", true, true, SystemKind::Mac).can_open_in_lockdown);
    assert!(
        !saved_file_verdict(Some("run.command."), Some("html"), "d", true, true, SystemKind::Mac).can_open_in_lockdown
    );
    assert!(saved_file_verdict(Some("attachment.txt"), None, "d", false, true, SystemKind::Mac).needs_preview_warning);
    assert!(saved_file_verdict(Some(""), None, "d", false, false, SystemKind::Mac).needs_preview_warning);
    assert!(!saved_file_verdict(Some("attachment.txt"), None, "d", false, false, SystemKind::Mac).needs_preview_warning);
    assert!(saved_file_verdict(Some("attachment.txt"), Some("html"), "d", true, true, SystemKind::Mac).needs_preview_warning);
    assert!(!saved_file_verdict(Some("attachment.txt"), Some("txt"), "d", true, true, SystemKind::Mac).needs_preview_warning);
}

#[test]
fn restore_folder_paths_timestamps_and_auto_download_rules() {
    let home = "/tmp/home";
    let standard = "/tmp/home/Downloads";
    assert_eq!(restore_folder_parents("", standard, home, false), None);
    assert_eq!(restore_folder_parents("/tmp/home/a", standard, "", false), None);
    assert_eq!(restore_folder_parents("/tmp/home/../a", standard, home, false), None);
    assert_eq!(restore_folder_parents("/tmp/home/missing/../d", standard, home, false), None);
    let (is_std, parents) = restore_folder_parents("/tmp/home/a", standard, home, false).unwrap();
    assert!(!is_std);
    assert_eq!(parents, vec!["/tmp/home"]);
    let (is_std, parents) = restore_folder_parents("/tmp/home/Downloads/", standard, home, false).unwrap();
    assert!(is_std);
    assert_eq!(parents, vec!["/tmp/home", "/tmp", "/"]);
    assert!(path_starts_with("/tmp/home/kept", "/tmp/home", false));
    assert!(!path_starts_with("/tmp/home2", "/tmp/home", false));

    let (is_std, _) = restore_folder_parents(
        "c:\\users\\me\\downloads\\",
        "C:/Users/Me/Downloads",
        "C:\\Users\\Me",
        true,
    )
    .unwrap();
    assert!(is_std);
    assert_eq!(restore_folder_parents("C:\\Users\\Me\\missing\\..\\escape", standard, "C:\\Users\\Me", true), None);
    assert!(path_starts_with("c:\\users\\me\\sub", "C:/Users/Me", true));

    assert_eq!(clamp_downloaded_timestamp(f64::NAN), 0);
    assert_eq!(clamp_downloaded_timestamp(f64::INFINITY), 0);
    assert_eq!(clamp_downloaded_timestamp(1_700_000_000.9), 1_700_000_000);
    assert_eq!(clamp_downloaded_timestamp(1e20), i32::MAX);
    assert_eq!(clamp_downloaded_timestamp(-1e20), i32::MIN);

    let base = AutoDownloadRule {
        enabled: true,
        lockdown_restricts: false,
        trusts_image: false,
        peer_kind: 0,
        media_kind: 1,
        is_local_file: false,
        file_size: 100,
        photo_flags: 1,
        video_flags: 1,
        files_flags: 1,
        video_limit: 500,
        files_limit: 500,
    };
    assert!(auto_download_allowed(base, false));
    assert!(!auto_download_allowed(AutoDownloadRule { enabled: false, ..base }, false));
    assert!(!auto_download_allowed(AutoDownloadRule { lockdown_restricts: true, ..base }, false));
    assert!(auto_download_allowed(AutoDownloadRule { lockdown_restricts: true, trusts_image: true, ..base }, false));
    assert!(!auto_download_allowed(AutoDownloadRule { media_kind: 4, ..base }, true));
    assert!(!auto_download_allowed(AutoDownloadRule { media_kind: 4, is_local_file: true, ..base }, false));
    assert!(auto_download_allowed(AutoDownloadRule { media_kind: 3, file_size: 1024 * 1024, files_flags: 0, ..base }, false));
    assert!(!auto_download_allowed(AutoDownloadRule { media_kind: 3, file_size: 1024 * 1024 + 1, ..base }, false));
    assert!(!auto_download_allowed(AutoDownloadRule { media_kind: 2, file_size: 501, ..base }, false));
}

const WARNED_TYPES: &str = "\
    7z action alias apk app appex appimage applescript bash bat bin bundle bz2 class cmd com command \
    conf cpgz cpio csh deb desktop dmg docm dylib exe fileloc fish framework gz htm html img inetloc \
    ini ipa iso jar js jse kext ksh lnk lua lz lzma md mdimporter mhtml mjs mobileconfig mpkg msi osax \
    out php pkg pl plist plugin pm pptm prefpane ps1 psm1 py pyc pyw pyz pyzw qlgenerator rar rb rpm \
    run saver scpt scptd scr sh shtml so sparseimage svg tar tbz tcl tcsh terminal tgz tool txz url vbe \
    vbs webarchive webloc workflow wsf xhtm xhtml xip xlsm xpc xz zip zsh zst";

#[test]
fn a_file_name_that_ends_with_an_invisible_character_keeps_its_warning() {
    let verdict = |name: &str, mime: Option<&str>| {
        saved_file_verdict(Some(name), mime, "d", true, false, SystemKind::Mac)
    };
    for extension in WARNED_TYPES.split_whitespace() {
        for extension in [extension.to_owned(), extension.to_uppercase()] {
            let clean = verdict(&format!("a.txt.{extension}"), Some("txt"));
            let hidden = verdict(&format!("a.txt.{extension}\u{200b}"), Some("txt"));
            assert!(clean.needs_preview_warning && hidden.needs_preview_warning, "{extension}");
            assert_eq!(hidden.saved_extension, clean.saved_extension, "{extension}");
            assert_eq!(hidden.is_danger_auto_download, clean.is_danger_auto_download, "{extension}");
            assert_eq!(hidden.can_open_in_lockdown, clean.can_open_in_lockdown, "{extension}");
        }
    }
    let marks = [
        '\u{61c}', '\u{200e}', '\u{200f}', '\u{202a}', '\u{202b}', '\u{202c}', '\u{202d}', '\u{202e}', '\u{2066}',
        '\u{2067}', '\u{2068}', '\u{2069}',
    ];
    for mark in marks {
        assert_eq!(path_extension(&format!("a.dmg{mark}"), false), "", "{mark:?}");
        let marked = verdict(&format!("a.dmg{mark}"), Some("dmg"));
        assert!(marked.needs_preview_warning, "{mark:?}");
        assert_eq!(marked.save_panel_extension, "dmg", "{mark:?}");
    }
    for name in ["\u{200b}", "\u{200b}\u{200b}", "\u{200e}"] {
        let only = saved_file_verdict(Some(name), None, "d", false, false, SystemKind::Mac);
        assert!(only.needs_preview_warning, "{name:?}");
        assert!(!only.is_danger_auto_download, "{name:?}");
    }
    let plain = verdict("a.txt", Some("txt"));
    assert!(!plain.needs_preview_warning && !plain.is_danger_auto_download && !plain.can_open_in_lockdown);
    assert_eq!((plain.saved_extension.as_str(), plain.save_panel_extension.as_str()), ("txt", "txt"));
}

#[test]
fn every_type_kept_from_auto_download_also_warns_before_opening() {
    const BLOCKED: &str =
        "action app bin caction command csh mpkg osx pkg terminal url webarchive workflow xhtm";
    for extension in BLOCKED.split_whitespace() {
        assert!(is_danger_auto_download_extension(extension, SystemKind::Mac), "{extension}");
        assert!(is_preview_warning_extension(extension), "{extension}");
        let verdict = saved_file_verdict(Some(&format!("a.{extension}")), None, "d", true, false, SystemKind::Mac);
        assert!(verdict.is_danger_auto_download && verdict.needs_preview_warning, "{extension}");
    }
}

#[test]
fn extension_checks_match_regardless_of_case() {
    for ext in ["SH", "Html", "DMG", "Command"] {
        assert!(is_preview_warning_extension(ext), "{ext}");
        assert!(is_risky_file_extension(ext, SystemKind::Mac), "{ext}");
        assert!(is_risky_file_extension(ext, SystemKind::Linux), "{ext}");
        assert!(is_risky_file_extension(ext, SystemKind::Windows), "{ext}");
    }
    for ext in ["OSX", "CAction", "Command", "PKG"] {
        assert!(is_danger_auto_download_extension(ext, SystemKind::Mac), "{ext}");
    }
    for ext in ["HTML", "Htm", "XHTML"] {
        assert!(can_open_risky_extension(ext), "{ext}");
    }
    assert!(saved_file_verdict(Some("attachment.txt"), Some("HTML"), "d", true, true, SystemKind::Mac).needs_preview_warning);
    assert!(saved_file_verdict(Some("attachment.txt"), Some("SH"), "d", true, true, SystemKind::Linux).needs_preview_warning);
}

#[test]
fn non_ascii_and_mixed_case_extension_paths_match_lowercase_rules() {
    assert!(is_preview_warning_extension("ap\u{212a}"));
    assert!(is_preview_warning_extension("\u{212a}sh"));
    assert!(is_risky_for_linux("\u{212a}delnk"));
    assert!(is_risky_for_windows("xn\u{212a}"));
    assert!(!is_preview_warning_extension("\u{0130}so"));
    assert!(!is_preview_warning_extension("пдф"));
    assert!(!is_preview_warning_extension(""));
    assert!(!is_risky_for_windows("пдф"));
    assert!(!is_risky_for_linux("пдф"));
    assert!(is_document("отчёт.PDF", false));
    assert!(is_document("отчёт.DOCX", true));
    assert!(!is_document("отчёт.пдф", false));
    assert!(is_danger_auto_download_extension("CACTION", SystemKind::Mac));
    assert!(is_danger_auto_download_extension("\u{212a}delnk", SystemKind::Linux));
    assert!(!is_danger_auto_download_extension("пдф", SystemKind::Mac));
    assert!(can_open_risky_extension("XHTM"));
    assert!(!can_open_risky_extension("пдф"));

    let kelv = saved_file_verdict(Some("file.ap\u{212a}"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(kelv.needs_preview_warning);
    assert_eq!(kelv.saved_extension, "apk");

    let kelv_hidden = saved_file_verdict(Some("a.ap\u{212a}\u{200b}"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(kelv_hidden.needs_preview_warning);
    assert_eq!(kelv_hidden.saved_extension, "apk");

    let dot_leading = saved_file_verdict(Some(".SH"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(dot_leading.needs_preview_warning);

    let trailing_dot = saved_file_verdict(Some("file.command."), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(trailing_dot.needs_preview_warning);

    let plain_trailing_dot = saved_file_verdict(Some("file."), Some("sh"), "d", true, false, SystemKind::Mac);
    assert!(plain_trailing_dot.needs_preview_warning);

    let folder_dot = saved_file_verdict(Some("folder.command/file.txt"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(!folder_dot.needs_preview_warning);

    let none_name = saved_file_verdict(None, Some("HTML"), "2027-01-01", true, false, SystemKind::Mac);
    assert!(none_name.needs_preview_warning);

    let no_ext = saved_file_verdict(Some("readme"), None, "d", false, false, SystemKind::Mac);
    assert!(no_ext.needs_preview_warning);

    let cyr_safe = saved_file_verdict(Some("отчёт.TXT"), Some("txt"), "d", true, false, SystemKind::Linux);
    assert!(!cyr_safe.needs_preview_warning);
}

#[test]
fn a_neutral_name_never_hides_a_risky_extension() {
    for system in [SystemKind::Mac, SystemKind::Linux, SystemKind::Windows] {
        let windows = system == SystemKind::Windows;
        for name in [
            "run\u{378}.command",
            "a\u{378}.SH",
            "a.settingcontent-ms",
            "page\u{378}.html.",
            "run.command ",
            "a.ex\u{378}e",
            "a.txt",
        ] {
            let (stem, suffix) = resolve_download_name(name, None, windows).unwrap();
            let saved = download_candidate(&stem, &suffix, windows, 0, None);
            let fallback = download_candidate("file", neutral_suffix(&suffix), windows, 0, None);
            let original = path_extension(&saved, windows).to_lowercase();
            let neutral = path_extension(&fallback, windows).to_lowercase();
            assert!(neutral == original || neutral.is_empty(), "{system:?} {name:?}");
            if is_risky_file_extension(&original, system) {
                assert_eq!(neutral, original, "{system:?} {name:?}");
            }
            if is_risky_file_extension(&neutral, system) {
                for lockdown in [false, true] {
                    let verdict = saved_file_verdict(Some(name), None, "", true, lockdown, system);
                    assert!(verdict.needs_preview_warning, "{system:?} {name:?}");
                }
            }
        }
    }
}

#[test]
fn non_ascii_and_mixed_case_extension_paths_match_lowercase_rules() {
    assert!(is_preview_warning_extension("ap\u{212a}"));
    assert!(is_preview_warning_extension("\u{212a}sh"));
    assert!(is_risky_for_linux("\u{212a}delnk"));
    assert!(is_risky_for_windows("xn\u{212a}"));
    assert!(!is_preview_warning_extension("\u{0130}so"));
    assert!(!is_preview_warning_extension("пдф"));
    assert!(!is_preview_warning_extension(""));
    assert!(!is_risky_for_windows("пдф"));
    assert!(!is_risky_for_linux("пдф"));
    assert!(is_document("отчёт.PDF", false));
    assert!(is_document("отчёт.DOCX", true));
    assert!(!is_document("отчёт.пдф", false));
    assert!(is_danger_auto_download_extension("CACTION", SystemKind::Mac));
    assert!(is_danger_auto_download_extension("\u{212a}delnk", SystemKind::Linux));
    assert!(!is_danger_auto_download_extension("пдф", SystemKind::Mac));
    assert!(can_open_risky_extension("XHTM"));
    assert!(!can_open_risky_extension("пдф"));

    let kelv = saved_file_verdict(Some("file.ap\u{212a}"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(kelv.needs_preview_warning);
    assert_eq!(kelv.saved_extension, "apk");

    let kelv_hidden = saved_file_verdict(Some("a.ap\u{212a}\u{200b}"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(kelv_hidden.needs_preview_warning);
    assert_eq!(kelv_hidden.saved_extension, "apk");

    let dot_leading = saved_file_verdict(Some(".SH"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(dot_leading.needs_preview_warning);

    let trailing_dot = saved_file_verdict(Some("file.command."), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(trailing_dot.needs_preview_warning);

    let plain_trailing_dot = saved_file_verdict(Some("file."), Some("sh"), "d", true, false, SystemKind::Mac);
    assert!(plain_trailing_dot.needs_preview_warning);

    let folder_dot = saved_file_verdict(Some("folder.command/file.txt"), Some("txt"), "d", true, false, SystemKind::Mac);
    assert!(!folder_dot.needs_preview_warning);

    let none_name = saved_file_verdict(None, Some("HTML"), "2027-01-01", true, false, SystemKind::Mac);
    assert!(none_name.needs_preview_warning);

    let no_ext = saved_file_verdict(Some("readme"), None, "d", false, false, SystemKind::Mac);
    assert!(no_ext.needs_preview_warning);

    let cyr_safe = saved_file_verdict(Some("отчёт.TXT"), Some("txt"), "d", true, false, SystemKind::Linux);
    assert!(!cyr_safe.needs_preview_warning);
}
