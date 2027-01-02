mod support;

use std::cell::{Cell, RefCell};
use std::fs::{self, File};
use std::path::{Component, Path, PathBuf};
use std::time::{Duration, SystemTime};
use support::{Folder, Random, TestHost, fast, files, make_tree, names, pattern, put};
use telegram_export_archive::{Error, Host, Outcome, Settings, create_staging, run, sweep_staging};

const NAME: &str = "Telegram Export 2026-11-14 03.50";
const PASSWORD: &str = "Kp7=mXq2!r";
const ID: &str = "0E7D1A52-8C3B-4F6A-9B10-5A4C2D3E4F";

struct Places {
    work: Folder,
    staging: PathBuf,
    out: PathBuf,
}

impl Places {
    fn new(name: &str) -> Self {
        let work = Folder::new(name);
        Self { staging: work.path().join("ExportStaging.noindex"), out: work.folder("Downloads"), work }
    }

    fn run(&self, folder: &str, host: &mut TestHost, produce: impl FnOnce(&Path, &mut dyn Host) -> bool) -> Outcome {
        self.run_into(&self.out, folder, host, produce)
    }

    fn run_into(
        &self,
        out: &Path,
        folder: &str,
        host: &mut TestHost,
        produce: impl FnOnce(&Path, &mut dyn Host) -> bool,
    ) -> Outcome {
        let settings = Settings { chunk_size: 8_192, removes_source_files: true, ..fast(NAME, PASSWORD) };
        let outcome = run(&self.staging, out, folder, &settings, host, produce);
        assert_eq!(names(&self.staging), Vec::<String>::new());
        outcome
    }

    fn crashed(&self, number: u32, partial: Option<&Path>) -> String {
        let name = format!("staging-{ID}{number:02}");
        put(&self.staging, &format!("{name}/ChatExport_Secret/messages.html"), b"plaintext");
        put(&self.staging, &format!("{name}/.lock"), &[]);
        if let Some(partial) = partial {
            put(&self.staging, &format!("{name}/.partial-path"), partial.to_str().expect("text").as_bytes());
        }
        name
    }

    fn sweep(&self, now: SystemTime) -> Vec<String> {
        let mut random = Random(77);
        let mut removed = sweep_staging(&self.staging, now, &mut |bytes| {
            random.fill(bytes);
            Ok(())
        });
        removed.sort_unstable();
        removed
    }

    fn create(&self) -> Result<telegram_export_archive::Temporary, Error> {
        let mut random = Random(78);
        create_staging(&self.staging, &mut |bytes| {
            random.fill(bytes);
            Ok(())
        })
    }
}

fn tree(folder: &Path, _: &mut dyn Host) -> bool {
    !make_tree(folder).is_empty()
}

fn is_partial(name: &str) -> bool {
    name.starts_with(".Telegram Export.") && name.ends_with(".partial")
}

#[test]
fn success_leaves_only_the_export() {
    let places = Places::new("success");
    let (staged, records) = (RefCell::new(PathBuf::new()), RefCell::new(Vec::new()));
    let mut host = TestHost::new(1);
    host.progress = Box::new(|_| {
        let record = staged.borrow().with_file_name(".partial-path");
        records.borrow_mut().extend(fs::read_to_string(record));
    });
    let outcome = places.run("ChatExport_Чат", &mut host, |folder, host| {
        *staged.borrow_mut() = folder.into();
        tree(folder, host)
    });
    assert_eq!(outcome, Outcome::Exported(places.out.join(NAME)));
    assert_eq!(names(&places.out), [NAME]);
    let staged = staged.borrow();
    assert!(staged.starts_with(&places.staging) && staged.ends_with("ChatExport_Чат") && !staged.exists());
    assert!(!records.borrow().is_empty());
    for record in records.borrow().iter().map(Path::new) {
        assert_eq!(record.parent(), Some(places.out.as_path()));
        assert!(record.file_name().and_then(|name| name.to_str()).is_some_and(is_partial));
    }
}

#[test]
fn names_and_texts_do_not_leak() {
    let places = Places::new("leaks");
    let title = "Secret Ops 🕵️ Чат";
    let folder_name = format!("ChatExport_{title}");
    let mut secrets =
        vec![title.to_string(), folder_name.clone(), "Привет".into(), "line — hello".into(), "Café 日本語.pdf".into()];
    let outcome = places.run(&folder_name, &mut TestHost::new(2), |folder, _| {
        put(folder, "photos/passport_scan_holiday.pdf", b"a text that nobody else may read");
        secrets.extend(make_tree(folder).iter().flat_map(|path| path.split('/')).map(String::from));
        true
    });
    let Outcome::Exported(path) = outcome else { panic!("{outcome:?}") };
    secrets.push("a text that nobody else may read".into());
    secrets.retain(|secret| secret.len() >= 6);
    assert!(secrets.len() > 8);
    let path_text = path.to_string_lossy();
    assert!(secrets.iter().all(|secret| !path_text.contains(secret.as_str())));
    assert_eq!(names(&path), ["Telegram Export.html", "data"]);
    let written = files(&path);
    assert!(written.len() > 8);
    for name in written {
        if name != "Telegram Export.html" {
            let parts: Vec<&str> = name.split(['/', '.']).collect();
            let ["data", folder, id, index, "js"] = parts[..] else { panic!("{name}") };
            assert!(id.len() == 16 && id.starts_with(folder) && folder.len() == 2, "{name}");
            assert!(id.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f')) && index.parse::<u32>().is_ok());
        }
        let bytes = fs::read(path.join(&name)).expect("a file");
        let text = String::from_utf8(bytes).expect("text");
        assert!(secrets.iter().all(|secret| !text.contains(secret.as_str()) && !name.contains(secret.as_str())));
    }
}

#[test]
fn failure_and_cancelling_clean_up() {
    let places = Places::new("cleaning");
    let failed = places.run("Failed", &mut TestHost::new(3), |folder, host| !tree(folder, host));
    assert_eq!(failed, Outcome::ExportFailed);
    let (is_cancelled, saw_partial) = (Cell::new(false), Cell::new(false));
    let mut host = TestHost::new(4);
    host.is_cancelled = Box::new(|| is_cancelled.get());
    let outcome = places.run("Cancelled", &mut host, |folder, host| {
        is_cancelled.set(true);
        !tree(folder, host)
    });
    assert_eq!(outcome, Outcome::Cancelled);
    is_cancelled.set(false);
    host.progress = Box::new(|fraction| {
        if fraction > 0.3 && !is_cancelled.replace(true) {
            saw_partial.set(names(&places.out).iter().any(|name| is_partial(name)));
        }
    });
    assert_eq!(places.run("CancelledWriting", &mut host, tree), Outcome::Cancelled);
    assert!(saw_partial.get());
    let settings = fast(NAME, "");
    let refused = run(&places.staging, &places.out, "Empty", &settings, &mut TestHost::new(5), |_, _| {
        panic!("nothing is exported without a password")
    });
    assert_eq!(refused, Outcome::Failed(Error::InvalidPassword));
    assert_eq!(names(&places.out), Vec::<String>::new());
}

#[test]
fn a_cancel_that_races_the_end_removes_the_export() {
    let places = Places::new("race");
    let mut host = TestHost::new(6);
    host.is_cancelled = Box::new(|| places.out.join(NAME).exists());
    assert_eq!(places.run("Raced", &mut host, tree), Outcome::Cancelled);
    assert_eq!(names(&places.out), Vec::<String>::new());
}

#[test]
fn failures_name_the_side_that_failed() {
    let places = Places::new("sides");
    let nothing = places.run("Nothing", &mut TestHost::new(7), |_, _| true);
    assert!(matches!(nothing, Outcome::StagingFailed(Error::NotAFolder(path)) if path.ends_with("Nothing")));
    let missing = places.work.path().join("does-not-exist");
    let outcome = places.run_into(&missing, "Missing", &mut TestHost::new(8), tree);
    assert_eq!(outcome, Outcome::Failed(Error::Io { operation: "open", path: missing, code: 2 }));
    let blocked = Places { staging: places.work.path().join("file/staging"), out: places.out.clone(), ..places };
    put(blocked.work.path(), "file", &[1]);
    let outcome =
        run(&blocked.staging, &blocked.out, "Blocked", &fast(NAME, PASSWORD), &mut TestHost::new(9), |_, _| {
            panic!("nothing is exported without a private folder")
        });
    assert!(matches!(outcome, Outcome::StagingFailed(Error::Io { operation: "mkdir", .. })));
    assert_eq!(names(&blocked.out), Vec::<String>::new());
}

#[cfg(unix)]
#[test]
fn a_folder_that_refuses_files_is_reported() {
    use std::os::unix::fs::PermissionsExt;
    let places = Places::new("denied");
    let denied = places.work.folder("ReadOnly");
    let allow = |mode| fs::set_permissions(&denied, fs::Permissions::from_mode(mode)).expect("the permissions");
    allow(0o500);
    let is_enforced = fs::create_dir(denied.join("probe")).is_err();
    let outcome = places.run_into(&denied, "Denied", &mut TestHost::new(10), tree);
    allow(0o755);
    if is_enforced {
        assert!(matches!(&outcome, Outcome::Failed(error) if error.is_permission_denied() && !error.is_disk_full()));
        assert_eq!(names(&denied), Vec::<String>::new());
    }
}

#[test]
fn two_exports_are_independent() {
    let places = Places::new("two");
    let written = [11, 12].map(|seed| {
        let outcome = places.run("Same", &mut TestHost::new(seed), tree);
        let Outcome::Exported(path) = outcome else { panic!("{outcome:?}") };
        (files(&path.join("data")), path)
    });
    assert_eq!(names(&places.out), [NAME.into(), format!("{NAME} 2")]);
    assert_ne!(written[0].1, written[1].1);
    assert!(written[0].0.iter().all(|name| !written[1].0.contains(name)));
}

#[test]
fn unusable_folder_names_get_a_plain_one() {
    let places = Places::new("plain");
    for name in ["", ".", "..", "../outside", "a/b", "/", "nul\0"] {
        let staged = RefCell::new(None);
        let outcome = places.run(name, &mut TestHost::new(13), |folder, host| {
            staged.replace(Some(folder.to_path_buf()));
            tree(folder, host)
        });
        assert!(matches!(outcome, Outcome::Exported(_)), "{name}");
        let staged = staged.into_inner().expect("a folder");
        assert!(
            staged.ends_with("ChatExport")
                && staged.parent().is_some_and(|parent| parent.parent() == Some(&places.staging))
        );
    }
}

#[test]
fn staging_is_private_and_swept_by_its_lock() {
    let places = Places::new("sweeping");
    let staging = places.create().expect("a private folder");
    let lock = staging.path.join(".lock");
    assert!(lock.exists() && !File::open(&lock).is_ok_and(|file| file.try_lock().is_ok()));
    #[cfg(unix)]
    for folder in [&staging.path, &places.staging] {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(fs::metadata(folder).expect("a folder").permissions().mode() & 0o777, 0o700);
    }
    let partial = |number: u32| places.out.join(format!(".Telegram Export.{ID}{number:02}.partial"));
    put(&partial(1), "data/ab/abababababababab.0.js", &[1, 2, 3]);
    put(&partial(1), ".lock", &[]);
    put(&places.out, &format!(".Telegram Export.{ID}02.partial"), &[1, 2, 3]);
    put(&places.out, "important.txt", b"keep");
    let precious = places.work.folder("Downloads/Telegram Export 2026-11-01 10.00");
    put(&partial(3), ".lock", &[]);
    let depth = std::env::current_dir().expect("the current folder").components().count();
    let is_named = |part: &Component| matches!(part, Component::Normal(_));
    let relative =
        PathBuf::from("../".repeat(depth)).join(partial(3).components().filter(is_named).collect::<PathBuf>());
    let removed = [
        places.crashed(20, Some(&partial(1))),
        places.crashed(21, Some(&partial(2))),
        places.crashed(22, Some(&places.out.join("important.txt"))),
        places.crashed(23, Some(&precious)),
        places.crashed(24, Some(&relative)),
        places.crashed(25, Some(Path::new(&"/long".repeat(1_000)))),
        places.crashed(26, None),
    ];
    let held = places.crashed(27, None);
    let holder = hold(&places.staging.join(&held).join(".lock"));
    let fresh = format!("staging-{ID}28");
    for name in [&fresh, "keep-me", "staging-", "staging-1"] {
        fs::create_dir(places.staging.join(name)).expect("a folder");
    }
    assert_eq!(places.sweep(SystemTime::now()), removed);
    assert!(!partial(1).exists() && !partial(2).exists() && partial(3).exists());
    assert!(precious.exists() && places.out.join("important.txt").exists());
    assert_eq!(places.sweep(SystemTime::now() + Duration::from_secs(3_600)), [fresh]);
    let own = staging.path.file_name().and_then(|name| name.to_str()).expect("a name").to_string();
    let mut left = vec![own, held, "keep-me".into(), "staging-".into(), "staging-1".into()];
    left.sort_unstable();
    assert_eq!(names(&places.staging), left);
    drop(staging);
    drop(holder);
    assert_eq!(names(&places.staging).len(), 4);
    assert_eq!(places.sweep(SystemTime::now()).len(), 1);
    assert_eq!(names(&places.staging), ["keep-me", "staging-", "staging-1"]);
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
fn a_staging_root_that_is_a_link_is_refused() {
    let places = Places::new("root");
    let elsewhere = places.work.folder("elsewhere");
    std::os::unix::fs::symlink(&elsewhere, &places.staging).expect("a link");
    assert!(matches!(places.create(), Err(Error::Io { operation: "mkdir", code: 20, .. })));
    assert_eq!(names(&elsewhere), Vec::<String>::new());
}

#[cfg(windows)]
#[test]
fn removing_staged_files_waits_for_another_reader() {
    use std::os::windows::fs::OpenOptionsExt;
    let places = Places::new("reader");
    let staging = places.create().expect("a private folder");
    put(&staging.path, "messages.html", b"plaintext");
    let page = staging.path.join("messages.html");
    let reader = File::options().read(true).share_mode(1).open(page).expect("a reader");
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(300));
        drop(reader);
    });
    drop(staging);
    assert_eq!(names(&places.staging), Vec::<String>::new());
}

#[test]
fn a_private_folder_is_made_with_its_parents() {
    let places = Places::new("parents");
    let places = Places { staging: places.work.path().join("a/b/ExportStaging.noindex"), ..places };
    let staging = places.create().expect("a private folder");
    put(&staging.path, "a.bin", &pattern(10, 1));
    assert_eq!(names(&places.staging).len(), 1);
    drop(staging);
    assert_eq!(names(&places.staging), Vec::<String>::new());
}
