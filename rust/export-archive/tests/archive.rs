mod support;

use std::cell::Cell;
use std::collections::HashSet;
use std::fs::{self, File};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::time::{Duration, SystemTime};
use support::{Folder, Random, TestHost, fast, files, make_tree, names, pattern, put};
use telegram_export_archive::{
    DEFAULT_CHUNK_SIZE, DEFAULT_ITERATIONS, Error, SAFETY_MARGIN, Settings, VIEWER_FILE_NAME, new_password,
    remove_leftover_partials, required_space, write,
};

const NAME: &str = "Telegram Export 2026-11-14 03.50";
const PASSWORD: &str = "Kp7=mXq2!r";
const ID: &str = "0E7D1A52-8C3B-4F6A-9B10-5A4C2D3E4F";

fn filled(random: &mut Random) -> impl FnMut(&mut [u8]) -> Result<(), Error> {
    |bytes| {
        random.fill(bytes);
        Ok(())
    }
}

#[test]
fn passwords_have_every_kind_of_letter() {
    let mut random = Random(7);
    let mut random = filled(&mut random);
    let (mut seen, mut letters) = (HashSet::new(), HashSet::new());
    for _ in 0..3_000 {
        let password = new_password(&mut random).expect("a password");
        assert_eq!(password.len(), 10);
        let has = |kind: fn(&u8) -> bool| password.as_bytes().iter().any(kind);
        assert!(has(u8::is_ascii_uppercase) && has(u8::is_ascii_lowercase) && has(u8::is_ascii_digit));
        assert!(has(|letter| b"!%*+-=?".contains(letter)));
        letters.extend(password.bytes());
        assert!(seen.insert(password));
    }
    assert_eq!(letters.len(), 63);
    assert!(b"0O1lIo\"'`\\^~@#$&|<>{}[]/ ".iter().all(|letter| !letters.contains(letter)));
}

#[test]
fn passwords_are_drawn_evenly() {
    let mut stream = [255, 0, 252, 24, 253, 48, 254, 56, 1, 2, 3, 4, 5, 251, 7].into_iter();
    let password = new_password(&mut |bytes| {
        bytes.fill_with(|| stream.next().unwrap_or(255));
        Ok(())
    });
    assert_eq!(password.as_deref(), Ok("Aa2!BCDEF?"));
    let mut attempts = 0;
    let password = new_password(&mut |bytes| {
        attempts += 1;
        bytes.fill(u8::from(attempts > 1));
        if attempts > 1 {
            bytes[..4].copy_from_slice(&[0, 24, 48, 56]);
        }
        Ok(())
    });
    assert_eq!((password.as_deref(), attempts), (Ok("Aa2!BBBBBB"), 2));
    let refused = new_password(&mut |bytes| {
        bytes.fill(0);
        Ok(())
    });
    assert_eq!(refused, Err(Error::RandomUnavailable(-1)));
    for good in [0, 1] {
        let mut draws = 0;
        let refused = new_password(&mut |bytes| {
            draws += 1;
            bytes.fill(255);
            if draws > good { Err(Error::RandomUnavailable(5)) } else { Ok(()) }
        });
        assert_eq!((refused, draws), (Err(Error::RandomUnavailable(5)), good + 1));
    }
}

#[test]
fn a_large_file_is_split_by_the_default_settings() {
    assert_eq!((DEFAULT_ITERATIONS, DEFAULT_CHUNK_SIZE), (600_000, 4 << 20));
    let work = Folder::new("large");
    let source = work.folder("source");
    put(&source, "video.mp4", &pattern((9 << 20) + 7, 5));
    let settings = Settings { iterations: 10, ..Settings::new(NAME, PASSWORD) };
    let path = write(&source, &work.folder("out"), &settings, &mut TestHost::new(1)).expect("an export");
    let size = |name: &String| fs::metadata(path.join("data").join(name)).expect("a file").len();
    let mut sizes: Vec<u64> = files(&path.join("data")).iter().map(size).collect();
    sizes.sort_unstable();
    let written = |size: u64| (size + 48).div_ceil(3) * 4 + 30;
    assert_eq!(sizes[1..], [written((1 << 20) + 7), written(4 << 20), written(4 << 20)]);
    assert_eq!(files(&source), Vec::<String>::new());
}

#[test]
fn an_export_holds_the_page_and_unreadable_names() {
    let work = Folder::new("page");
    let source = work.folder("source");
    let tree = make_tree(&source);
    let out = work.folder("out");
    let path = write(&source, &out, &fast(NAME, PASSWORD), &mut TestHost::new(2)).expect("an export");
    assert_eq!(path, out.join(NAME));
    assert_eq!(names(&out), [NAME]);
    assert_eq!(names(&path), [VIEWER_FILE_NAME, "data"]);
    assert_eq!(files(&source), tree);
    for name in files(&path.join("data")) {
        let parts: Vec<&str> = name.split(['/', '.']).collect();
        let [folder, id, index, "js"] = parts[..] else { panic!("{name}") };
        assert!(id.len() == 16 && id.starts_with(folder) && folder.len() == 2, "{name}");
        assert!(id.bytes().all(|letter| letter.is_ascii_hexdigit()) && index.parse::<u32>().is_ok(), "{name}");
    }
    let page = fs::read_to_string(path.join(VIEWER_FILE_NAME)).expect("a page");
    for part in ["http://", "https://", "fetch(", "XMLHttpRequest", "__TGX_CONFIGURATION__"] {
        assert!(!page.contains(part), "{part}");
    }
    assert!(page.contains("<title>Telegram Export</title>") && page.contains("Content-Security-Policy"));
    assert_eq!(page.matches("<script").count(), 2);
    assert!(page.contains("\"format\":1"));
    let export_start = page.find("\"export\":\"").expect("export id") + "\"export\":\"".len();
    let export_id = &page[export_start..export_start + 32];
    assert!(export_id.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f')));
    assert_eq!(&page[export_start + 32..export_start + 33], "\"");
}

#[test]
fn source_files_are_removed_as_they_are_encrypted() {
    let work = Folder::new("remove-source");
    let source = work.folder("source");
    make_tree(&source);
    let settings = Settings { removes_source_files: true, ..fast(NAME, PASSWORD) };
    write(&source, &work.folder("out"), &settings, &mut TestHost::new(15)).expect("an export");
    assert_eq!(files(&source), Vec::<String>::new());
}

#[test]
fn taken_names_are_left_alone() {
    let work = Folder::new("names");
    let (source, out) = (work.folder("source"), work.folder("out"));
    make_tree(&source);
    put(&out, &format!("{NAME}/notes.txt"), b"mine");
    fs::create_dir(out.join(format!("{NAME} 2"))).expect("a folder");
    put(&out, &format!("{NAME} 3"), b"file");
    let path = write(&source, &out, &fast(NAME, PASSWORD), &mut TestHost::new(3)).expect("an export");
    assert_eq!(path, out.join(format!("{NAME} 4")));
    assert_eq!(names(&out.join(NAME)), ["notes.txt"]);
    assert_eq!(names(&out.join(format!("{NAME} 2"))), Vec::<String>::new());
    assert_eq!(fs::read(out.join(format!("{NAME} 3"))).ok().as_deref(), Some(b"file".as_slice()));
    for name in ["", ".hidden", "a/b"] {
        let out = work.folder("neutral");
        let path = write(&source, &out, &fast(name, PASSWORD), &mut TestHost::new(4)).expect("an export");
        assert_eq!(path.parent(), Some(out.as_path()));
        assert!(
            path.file_name().and_then(|name| name.to_str()).is_some_and(|name| name.starts_with("Telegram Export"))
        );
    }
}

#[test]
fn only_stale_leftovers_are_removed() {
    let work = Folder::new("leftovers");
    let out = work.folder("out");
    let partial = |number: u32| format!(".Telegram Export.{ID}{number:02}.partial");
    let folder = |name: String, is_locked: bool| {
        fs::create_dir_all(out.join(&name).join("data")).expect("a folder");
        if is_locked {
            put(&out, &format!("{name}/.lock"), &[]);
        }
        name
    };
    let (stale, live, fresh) = (folder(partial(1), true), folder(partial(2), true), folder(partial(3), false));
    let old_file = partial(4);
    put(&out, &old_file, &[7]);
    let alike = [
        format!(".Telegram Export.{}10.partial", ID.to_lowercase()),
        format!(".Telegram Export.123.{ID}11.partial"),
        format!(".Other.{ID}12.partial"),
        format!("Telegram Export.{ID}13.partial"),
        ".Telegram Export.not-a-uuid.partial".into(),
    ]
    .map(|name| folder(name, true));
    let precious = work.folder("precious");
    put(&precious, "keep.txt", b"keep");
    let is_linked = link_folder(&precious, &out.join(partial(5)));
    let holder = hold(&out.join(&live).join(".lock"));
    let mut random = Random(9);
    let mut removed = remove_leftover_partials(&out, SystemTime::now(), &mut filled(&mut random));
    removed.sort_unstable();
    assert_eq!(removed, [stale, old_file]);
    let later = SystemTime::now() + Duration::from_secs(3_600);
    assert_eq!(remove_leftover_partials(&out, later, &mut filled(&mut random)), [fresh]);
    assert!(out.join(&live).exists() && alike.iter().all(|name| out.join(name).exists()));
    assert_eq!(fs::symlink_metadata(out.join(partial(5))).is_ok(), is_linked);
    assert_eq!(names(&precious), ["keep.txt"]);
    let source = work.folder("source");
    put(&source, "a.txt", b"x");
    write(&source, &out, &fast(NAME, PASSWORD), &mut TestHost::new(5)).expect("an export");
    assert!(out.join(&live).exists());
    drop(holder);
    assert_eq!(remove_leftover_partials(&out, SystemTime::now(), &mut filled(&mut random)), [live]);
    if is_linked {
        unlink_folder(&out.join(partial(5)));
    }
}

fn hold(lock: &Path) -> File {
    let file = File::options().read(true).write(true).open(lock).expect("a lock");
    if cfg!(unix) {
        file.lock().expect("the lock");
    }
    file
}

#[cfg(unix)]
#[test]
fn leftovers_of_others_are_left_alone() {
    use std::os::unix::fs::{MetadataExt, chown};
    let work = Folder::new("others");
    let name = format!(".Telegram Export.{ID}01.partial");
    put(&work.path().join(&name), ".lock", &[]);
    let owner = fs::metadata(work.path()).expect("a folder").uid();
    let is_another = chown(work.path().join(&name), Some(owner + 1), None).is_ok();
    let removed = remove_leftover_partials(work.path(), SystemTime::now(), &mut filled(&mut Random(9)));
    assert_eq!(removed.is_empty(), is_another);
}

#[cfg(unix)]
fn link_folder(target: &Path, link: &Path) -> bool {
    std::os::unix::fs::symlink(target, link).is_ok()
}

#[cfg(unix)]
fn unlink_folder(link: &Path) {
    fs::remove_file(link).expect("the link to go away");
}

#[cfg(windows)]
fn link_folder(target: &Path, link: &Path) -> bool {
    let mut command = std::process::Command::new("cmd");
    let Ok(mut child) = command.args(["/d", "/c", "mklink", "/J"]).args([link, target]).spawn() else { return false };
    for _ in 0..100 {
        if let Ok(Some(status)) = child.try_wait() {
            return status.success() && fs::symlink_metadata(link).is_ok();
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    let _ = child.kill();
    let _ = child.wait();
    fs::symlink_metadata(link).is_ok()
}

#[cfg(windows)]
fn unlink_folder(link: &Path) {
    fs::remove_dir(link).expect("the link to go away");
}

#[test]
fn free_space_counts_the_whole_export() {
    assert_eq!(required_space([], DEFAULT_CHUNK_SIZE), 4_096 + (1 << 20) + SAFETY_MARGIN);
    let gigabytes = 20 << 30;
    let required = required_space([gigabytes / 2, gigabytes / 2], DEFAULT_CHUNK_SIZE);
    assert!(required >= (gigabytes / 3 * 4) as i64 + SAFETY_MARGIN);
    assert!(required < (gigabytes as f64 * 1.36) as i64 + SAFETY_MARGIN);
    assert!(required_space([10; 1_000], DEFAULT_CHUNK_SIZE) >= 1_000 * 4_096 + SAFETY_MARGIN);
    assert_eq!(required_space([u64::MAX, u64::MAX], DEFAULT_CHUNK_SIZE), i64::MAX);
    let work = Folder::new("space");
    let (source, out) = (work.folder("source"), work.folder("out"));
    let tree = make_tree(&source);
    let mut host = TestHost::new(6);
    host.capacity = Box::new(|_| Some(100 << 20));
    let settings = Settings { removes_source_files: true, ..fast(NAME, PASSWORD) };
    let refused = write(&source, &out, &settings, &mut host);
    assert!(matches!(refused, Err(Error::InsufficientSpace { required, available })
        if required > SAFETY_MARGIN && available == 100 << 20));
    assert_eq!((files(&source), names(&out)), (tree, Vec::new()));
}

#[test]
fn writing_stops_when_free_space_runs_low() {
    let work = Folder::new("low");
    let (source, out) = (work.folder("source"), work.folder("out"));
    put(&source, "video.mp4", &pattern(400_000, 3));
    let mut calls = 0;
    let mut host = TestHost::new(7);
    host.capacity = Box::new(|_| {
        calls += 1;
        Some(if calls == 1 { 10 << 30 } else { SAFETY_MARGIN - 1 })
    });
    let settings = Settings { chunk_size: 4_096, space_check_interval: 16 << 10, ..fast(NAME, PASSWORD) };
    let stopped = write(&source, &out, &settings, &mut host);
    assert_eq!(stopped, Err(Error::LowDiskSpace { available: SAFETY_MARGIN - 1 }));
    drop(host);
    assert_eq!((calls, names(&out)), (2, Vec::new()));
}

#[test]
fn files_that_change_while_they_are_read_are_refused() {
    let work = Folder::new("changes");
    let (source, out) = (work.folder("source"), work.folder("out"));
    let settings = Settings { chunk_size: 1_000, ..fast(NAME, PASSWORD) };
    for size in [0, 2_499, 2_501, 90_000] {
        put(&source, "changing.bin", &pattern(2_500, 3));
        let mut host = TestHost::new(8);
        host.progress = Box::new(|_| put(&source, "changing.bin", &pattern(size, 3)));
        let refused = write(&source, &out, &settings, &mut host);
        assert_eq!(refused, Err(Error::SizeChanged(source.join("changing.bin"))));
        assert_eq!(names(&out), Vec::<String>::new());
    }
}

#[cfg(unix)]
#[test]
fn links_are_never_followed() {
    let work = Folder::new("links");
    let (source, out) = (work.folder("source"), work.folder("out"));
    put(&source, "a.txt", b"mine");
    put(work.path(), "secret.txt", b"four");
    assert!(link_folder(&work.path().join("secret.txt"), &source.join("link.txt")));
    let path = write(&source, &out, &fast(NAME, PASSWORD), &mut TestHost::new(9)).expect("an export");
    assert_eq!(files(&path).len(), 3);
    let mut host = TestHost::new(10);
    host.progress = Box::new(|_| {
        let _ = fs::remove_file(source.join("a.txt"));
        link_folder(&work.path().join("secret.txt"), &source.join("a.txt"));
    });
    let refused = write(&source, &out, &fast(NAME, PASSWORD), &mut host);
    assert!(matches!(refused, Err(Error::Io { operation: "open", path, .. }) if path == source.join("a.txt")));
    assert_eq!(names(&out), [NAME]);
}

#[test]
fn a_failing_caller_leaves_nothing_behind() {
    let work = Folder::new("failing");
    let (source, out) = (work.folder("source"), work.folder("out"));
    make_tree(&source);
    let settings = Settings { chunk_size: 1_000, ..fast(NAME, PASSWORD) };
    let calls = Cell::new(0);
    let mut host = TestHost::new(11);
    host.progress = Box::new(|_| {
        calls.set(calls.get() + 1);
        assert!(calls.get() < 20, "expected by the test");
    });
    assert!(catch_unwind(AssertUnwindSafe(|| write(&source, &out, &settings, &mut host))).is_err());
    assert_eq!((calls.get(), names(&out)), (20, Vec::new()));
}

#[cfg(windows)]
#[test]
fn publishing_waits_for_another_reader() {
    let work = Folder::new("reader");
    let (source, out) = (work.folder("source"), work.folder("out"));
    make_tree(&source);
    let is_opened = Cell::new(false);
    let mut host = TestHost::new(12);
    host.is_cancelled = Box::new(|| {
        let partial = out.join(names(&out).pop().unwrap_or_default());
        if let (false, Ok(reader)) = (is_opened.get(), File::open(partial.join(VIEWER_FILE_NAME))) {
            is_opened.set(true);
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(300));
                drop(reader);
            });
        }
        false
    });
    let path = write(&source, &out, &fast(NAME, PASSWORD), &mut host).expect("an export");
    assert!(is_opened.get());
    assert_eq!((path, names(&out)), (out.join(NAME), vec![NAME.into()]));
}

#[cfg(unix)]
#[test]
fn a_refused_rename_is_reported() {
    use std::os::unix::fs::PermissionsExt;
    let work = Folder::new("refused");
    let (source, out) = (work.folder("source"), work.folder("out"));
    make_tree(&source);
    let allow = |mode| fs::set_permissions(&out, fs::Permissions::from_mode(mode)).expect("the permissions");
    let mut host = TestHost::new(14);
    host.is_cancelled = Box::new(|| {
        if names(&out).iter().any(|name| out.join(name).join(VIEWER_FILE_NAME).exists()) {
            allow(0o500);
        }
        false
    });
    let refused = write(&source, &out, &fast(NAME, PASSWORD), &mut host);
    let is_enforced = fs::create_dir(out.join("probe")).is_err();
    allow(0o755);
    if is_enforced {
        assert!(matches!(&refused, Err(error @ Error::Io { operation: "rename", path, .. })
            if *path == out.join(NAME) && error.is_permission_denied()));
        assert!(!out.join(NAME).exists());
    }
}

#[test]
fn deep_folders_are_exported() {
    let work = Folder::new("deep");
    let mut source = work.folder("source");
    for _ in 0..6 {
        source.push(format!("{}x", "long folder ".repeat(5)));
    }
    fs::create_dir_all(&source).expect("a deep folder");
    let count = make_tree(&source).len();
    assert!(source.as_os_str().len() > 260 && count > 5);
    let settings = Settings { removes_source_files: true, ..fast(NAME, PASSWORD) };
    write(&source, &work.folder("out"), &settings, &mut TestHost::new(13)).expect("an export");
    assert_eq!(files(&source), Vec::<String>::new());
}
