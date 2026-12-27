use crate::error::Error;
use std::fs::{self, DirBuilder, File, Metadata, OpenOptions};
use std::io;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

pub use system::{DENIED, DISK_FULL, EXISTS, NOT_A_FOLDER, NOT_FOUND, code, is_valid_name};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    File,
    Folder,
    Other,
}

pub struct Info {
    pub kind: Kind,
    pub size: u64,
    pub modified: SystemTime,
    owner: u32,
}

impl Info {
    fn new(data: &Metadata) -> Self {
        let kind = match data.file_type() {
            kind if kind.is_dir() => Kind::Folder,
            kind if kind.is_file() => Kind::File,
            _ => Kind::Other,
        };
        Self {
            kind,
            size: data.len(),
            modified: data.modified().unwrap_or(SystemTime::UNIX_EPOCH),
            owner: system::owner(data),
        }
    }
}

pub fn info(path: &Path, operation: &'static str) -> Result<Info, Error> {
    let data = fs::symlink_metadata(system::native(path)).map_err(|error| Error::io(operation, path, &error))?;
    Ok(Info::new(&data))
}

pub fn target_info(path: &Path, operation: &'static str) -> Result<Info, Error> {
    let data = fs::metadata(system::native(path)).map_err(|error| Error::io(operation, path, &error))?;
    Ok(Info::new(&data))
}

pub fn names(folder: &Path) -> io::Result<Vec<Result<String, PathBuf>>> {
    let entries = fs::read_dir(system::native(folder))?;
    entries.map(|entry| Ok(entry?.file_name().into_string().map_err(|name| folder.join(name)))).collect()
}

pub fn is_folder(path: &Path) -> bool {
    info(path, "stat").is_ok_and(|info| info.kind == Kind::Folder)
}

pub fn make_folder(path: &Path, is_private: bool) -> io::Result<()> {
    let mut builder = DirBuilder::new();
    system::set_folder_mode(&mut builder, is_private);
    builder.create(system::native(path))
}

pub fn make_private_folders(path: &Path) -> io::Result<()> {
    let mut builder = DirBuilder::new();
    system::set_folder_mode(&mut builder, true);
    builder.recursive(true).create(path)
}

pub use system::restrict_to_owner;

pub fn open(path: &Path) -> Result<File, Error> {
    let mut options = OpenOptions::new();
    system::keep_links(options.read(true));
    options.open(system::native(path)).map_err(|error| Error::io("open", path, &error))
}

pub fn regular_size(file: &File, path: &Path) -> Result<u64, Error> {
    let data = file.metadata().map_err(|error| Error::io("stat", path, &error))?;
    if data.is_file() && !system::is_reparse_point(&data) {
        Ok(data.len())
    } else {
        Err(Error::InvalidName(path.into()))
    }
}

pub fn create(path: &Path) -> io::Result<File> {
    let mut options = OpenOptions::new();
    system::set_new_file(options.write(true).create_new(true));
    options.open(system::native(path))
}

pub fn remove(path: &Path) -> io::Result<()> {
    fs::remove_file(system::native(path))
}

pub fn remove_folder(path: &Path) -> bool {
    system::retrying_busy(|| fs::remove_dir_all(system::native(path))).is_ok()
}

pub use system::rename_to_a_new_name;

pub struct Lock(Option<File>);

impl Lock {
    pub fn create(path: &Path) -> Result<Self, Error> {
        let locked = system::create_locked(&system::native(path)).map_err(|error| Error::io("create", path, &error))?;
        Ok(Self(Some(locked)))
    }

    pub fn open(path: &Path) -> Result<Self, Error> {
        let locked = system::open_locked(&system::native(path)).map_err(|error| Error::io("create", path, &error))?;
        Ok(Self(Some(locked)))
    }

    pub fn is_free(path: &Path) -> bool {
        system::is_unlocked(&system::native(path))
    }

    pub fn remove_file(&mut self, path: &Path) -> Result<(), Error> {
        remove(path).map_err(|error| Error::io("unlink", path, &error))?;
        self.0 = None;
        Ok(())
    }

    pub fn discard(&mut self, folder: &Path) {
        if cfg!(windows) {
            self.0 = None;
        }
        remove_folder(folder);
        self.0 = None;
    }
}

pub struct Owner(Option<u32>);

impl Owner {
    pub fn of_new_files_in(folder: &Path, unused_name: &str) -> Self {
        if cfg!(windows) {
            return Self(Some(0));
        }
        let path = folder.join(unused_name);
        let owner = create(&path).and_then(|file| file.metadata()).map(|data| system::owner(&data));
        if owner.is_ok() {
            let _ = remove(&path);
        }
        Self(owner.ok())
    }

    pub fn owns(&self, info: &Info) -> bool {
        self.0 == Some(info.owner)
    }
}

#[cfg(unix)]
mod system {
    use std::borrow::Cow;
    use std::fs::{self, DirBuilder, File, Metadata, OpenOptions, Permissions, TryLockError};
    use std::io;
    use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
    use std::path::Path;

    const IS_LINUX: bool = cfg!(any(target_os = "linux", target_os = "android"));
    const NO_FOLLOW: i32 = match (IS_LINUX, cfg!(target_arch = "aarch64")) {
        (false, _) => 0x100,
        (true, false) => 0x2_0000,
        (true, true) => 0x8000,
    };

    pub const NOT_FOUND: i32 = 2;
    pub const EXISTS: [i32; 2] = [17, if IS_LINUX { 39 } else { 66 }];
    pub const NOT_A_FOLDER: i32 = 20;
    const INVALID: i32 = 22;
    pub const DISK_FULL: [i32; 2] = [28, if IS_LINUX { 122 } else { 69 }];
    pub const DENIED: [i32; 3] = [1, 13, 30];
    const OTHER: i32 = 5;

    pub fn native(path: &Path) -> Cow<'_, Path> {
        path.into()
    }

    pub fn code(error: &io::Error) -> i32 {
        error.raw_os_error().unwrap_or(match error.kind() {
            io::ErrorKind::InvalidInput => INVALID,
            _ => OTHER,
        })
    }

    pub fn is_valid_name(name: &str) -> bool {
        !name.contains('/')
    }

    pub fn owner(data: &Metadata) -> u32 {
        data.uid()
    }

    pub fn is_reparse_point(_: &Metadata) -> bool {
        false
    }

    pub fn set_folder_mode(builder: &mut DirBuilder, is_private: bool) {
        builder.mode(if is_private { 0o700 } else { 0o755 });
    }

    pub fn restrict_to_owner(path: &Path) -> io::Result<()> {
        if fs::symlink_metadata(path)?.mode() & 0o777 == 0o700 {
            return Ok(());
        }
        fs::set_permissions(path, Permissions::from_mode(0o700))
    }

    pub fn keep_links(options: &mut OpenOptions) {
        options.custom_flags(NO_FOLLOW);
    }

    pub fn set_new_file(options: &mut OpenOptions) {
        options.mode(0o644);
    }

    pub fn create_locked(path: &Path) -> io::Result<File> {
        let file = OpenOptions::new().read(true).write(true).create_new(true).mode(0o600).open(path)?;
        match file.lock() {
            Err(error) if error.kind() != io::ErrorKind::Unsupported => Err(error),
            _ => Ok(file),
        }
    }

    pub fn open_locked(path: &Path) -> io::Result<File> {
        let file = OpenOptions::new().read(true).open(path)?;
        match file.lock() {
            Err(error) if error.kind() != io::ErrorKind::Unsupported => Err(error),
            _ => Ok(file),
        }
    }

    pub fn is_unlocked(path: &Path) -> bool {
        let mut options = OpenOptions::new();
        keep_links(options.read(true));
        options.open(path).map_err(TryLockError::Error).and_then(|file| file.try_lock()).is_ok()
    }

    pub fn retrying_busy(mut body: impl FnMut() -> io::Result<()>) -> io::Result<()> {
        body()
    }

    pub fn rename_to_a_new_name(from: &Path, to: &Path) -> io::Result<()> {
        DirBuilder::new().mode(0o700).create(to)?;
        fs::rename(from, to).inspect_err(|_| {
            let _ = fs::remove_dir(to);
        })
    }
}

#[cfg(windows)]
mod system {
    use std::borrow::Cow;
    use std::ffi::OsString;
    use std::fs::{self, DirBuilder, File, Metadata, OpenOptions};
    use std::io;
    use std::os::windows::fs::{MetadataExt, OpenOptionsExt};
    use std::path::{Component, Path, PathBuf, Prefix};
    use std::time::Duration;

    const OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    const REPARSE_POINT: u32 = 0x400;
    const SHARE_DELETE: u32 = 4;
    const READ_AND_DELETE: u32 = 0x8001_0000;
    const RETRIES: usize = 20;
    const RETRY_DELAY: Duration = Duration::from_millis(100);

    pub const NOT_FOUND: i32 = 2;
    pub const EXISTS: [i32; 2] = [17, 41];
    pub const NOT_A_FOLDER: i32 = 20;
    const INVALID: i32 = 22;
    pub const DISK_FULL: [i32; 1] = [28];
    pub const DENIED: [i32; 3] = [1, 13, 30];
    const BUSY: i32 = 16;
    const OTHER: i32 = 5;

    pub fn native(path: &Path) -> Cow<'_, Path> {
        let full = std::path::absolute(path).unwrap_or_else(|_| path.into());
        let mut parts = full.components();
        let Some(Component::Prefix(prefix)) = parts.next() else { return full.into() };
        let mut start = OsString::from(r"\\?\");
        match prefix.kind() {
            Prefix::Disk(_) => start.push(prefix.as_os_str()),
            Prefix::UNC(server, share) => {
                for part in ["UNC".as_ref(), r"\".as_ref(), server, r"\".as_ref(), share] {
                    start.push(part);
                }
            }
            _ => return full.into(),
        }
        PathBuf::from(start).join(parts.as_path()).into()
    }

    pub fn code(error: &io::Error) -> i32 {
        match error.raw_os_error() {
            Some(2 | 3 | 15 | 21 | 53 | 67) => NOT_FOUND,
            Some(5) => 13,
            Some(19) => 30,
            Some(39 | 112 | 1295) => DISK_FULL[0],
            Some(80 | 183) => EXISTS[0],
            Some(145) => EXISTS[1],
            Some(267) => NOT_A_FOLDER,
            Some(32 | 33) => BUSY,
            Some(206) => 38,
            Some(123 | 161) => INVALID,
            None if error.kind() == io::ErrorKind::InvalidInput => INVALID,
            _ => OTHER,
        }
    }

    pub fn is_valid_name(name: &str) -> bool {
        !name.contains(|letter| letter < ' ' || "/\\:*?\"<>|".contains(letter))
    }

    pub fn owner(_: &Metadata) -> u32 {
        0
    }

    pub fn is_reparse_point(data: &Metadata) -> bool {
        data.file_attributes() & REPARSE_POINT != 0
    }

    pub fn set_folder_mode(_: &mut DirBuilder, _: bool) {}

    pub fn restrict_to_owner(_: &Path) -> io::Result<()> {
        Ok(())
    }

    pub fn keep_links(options: &mut OpenOptions) {
        options.custom_flags(OPEN_REPARSE_POINT);
    }

    pub fn set_new_file(options: &mut OpenOptions) {
        options.share_mode(0);
    }

    pub fn create_locked(path: &Path) -> io::Result<File> {
        OpenOptions::new().read(true).write(true).create_new(true).share_mode(SHARE_DELETE).open(path)
    }

    pub fn open_locked(path: &Path) -> io::Result<File> {
        let mut options = OpenOptions::new();
        keep_links(options.access_mode(READ_AND_DELETE).share_mode(0));
        options.open(path)
    }

    pub fn is_unlocked(path: &Path) -> bool {
        let mut options = OpenOptions::new();
        keep_links(options.access_mode(READ_AND_DELETE).share_mode(0));
        options.open(path).is_ok()
    }

    pub fn retrying_busy(mut body: impl FnMut() -> io::Result<()>) -> io::Result<()> {
        for _ in 0..RETRIES {
            match body() {
                Err(error) if code(&error) == BUSY => std::thread::sleep(RETRY_DELAY),
                result => return result,
            }
        }
        body()
    }

    pub fn rename_to_a_new_name(from: &Path, to: &Path) -> io::Result<()> {
        let (from, to) = (native(from), native(to));
        let mut attempts = 0..RETRIES;
        loop {
            if fs::symlink_metadata(&to).is_ok() {
                return Err(io::Error::from_raw_os_error(183));
            }
            match fs::rename(&from, &to) {
                Err(error) if [BUSY, 13].contains(&code(&error)) && attempts.next().is_some() => {
                    std::thread::sleep(RETRY_DELAY);
                }
                result => return result,
            }
        }
    }
}

#[cfg(all(test, windows))]
mod tests {
    use super::{names, system::native};
    use crate::error::Error;
    use std::io;
    use std::path::Path;

    #[test]
    fn paths_go_past_the_classic_limit() {
        let native = |path: &str| native(Path::new(path)).to_str().map(String::from);
        assert_eq!(native("C:/Users/Alice/./a//b/../Чат").as_deref(), Some(r"\\?\C:\Users\Alice\a\Чат"));
        assert_eq!(native("//server/share/a.txt").as_deref(), Some(r"\\?\UNC\server\share\a.txt"));
        assert_eq!(native(r"\\?\D:\a").as_deref(), Some(r"\\?\D:\a"));
    }

    #[test]
    fn errors_have_the_codes_of_swift() {
        let folder = Path::new("folder");
        let error = |number| Error::io("open", folder, &io::Error::from_raw_os_error(number));
        for (number, code) in [
            (2, 2),
            (3, 2),
            (5, 13),
            (15, 2),
            (19, 30),
            (21, 2),
            (32, 16),
            (33, 16),
            (39, 28),
            (53, 2),
            (67, 2),
            (80, 17),
            (87, 5),
            (112, 28),
            (123, 22),
            (145, 41),
            (161, 22),
            (183, 17),
            (206, 38),
            (267, 20),
            (1295, 28),
        ] {
            assert_eq!(error(number), Error::code("open", folder, code), "{number}");
        }
        assert!(error(5).is_permission_denied() && error(19).is_permission_denied() && !error(5).is_disk_full());
        assert!(error(112).is_disk_full() && !error(112).is_permission_denied());
        let missing = names(&std::env::temp_dir().join("export-archive-missing")).expect_err("no folder");
        assert_eq!(Error::io("open", folder, &missing), Error::code("open", folder, 2));
    }
}
