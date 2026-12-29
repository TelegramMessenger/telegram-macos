use crate::error::Error;
use crate::files::{self, Info, Kind, Lock, Owner};
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, SystemTime};

pub const LOCK_NAME: &str = ".lock";
const GRACE: Duration = Duration::from_secs(600);

static ACTIVE: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());

pub type Random<'a> = dyn FnMut(&mut [u8]) -> Result<(), Error> + 'a;

pub struct Pattern {
    pub prefix: &'static str,
    pub suffix: &'static str,
    pub is_private: bool,
    pub includes_files: bool,
    pub hides_lock_errors: bool,
}

pub struct Temporary {
    pub path: PathBuf,
    name: String,
    lock: Lock,
    is_kept: bool,
}

impl Pattern {
    pub fn matches(&self, name: &str) -> bool {
        let id = name.strip_prefix(self.prefix).and_then(|rest| rest.strip_suffix(self.suffix));
        id.is_some_and(|id| {
            id.len() == 36
                && id.bytes().enumerate().all(|(index, letter)| match index {
                    8 | 13 | 18 | 23 => letter == b'-',
                    _ => matches!(letter, b'0'..=b'9' | b'A'..=b'F'),
                })
        })
    }

    pub fn new_name(&self, random: &mut Random) -> Result<String, Error> {
        let mut id = [0; 16];
        random(&mut id)?;
        id[6] = id[6] & 0x0f | 0x40;
        id[8] = id[8] & 0x3f | 0x80;
        let digits: String = id.iter().map(|byte| format!("{byte:02X}")).collect();
        let parts = [&digits[..8], &digits[8..12], &digits[12..16], &digits[16..20], &digits[20..]];
        Ok(format!("{}{}{}", self.prefix, parts.join("-"), self.suffix))
    }

    pub fn create(&self, root: &Path, random: &mut Random) -> Result<Temporary, Error> {
        let name = self.new_name(random)?;
        let path = root.join(&name);
        active().insert(name.clone());
        let created = files::make_folder(&path, self.is_private).map_err(|error| Error::io("mkdir", &path, &error));
        let locked = created.and_then(|()| {
            if self.is_private {
                let _ = files::restrict_to_owner(&path);
            }
            Lock::create(&path.join(LOCK_NAME)).map_err(|error| {
                files::remove_folder(&path);
                match error {
                    Error::Io { code, .. } if self.hides_lock_errors => Error::code("mkdir", &path, code),
                    error => error,
                }
            })
        });
        match locked {
            Ok(lock) => Ok(Temporary { path, name, lock, is_kept: false }),
            Err(error) => {
                active().remove(&name);
                Err(error)
            }
        }
    }

    pub fn sweep(
        &self,
        root: &Path,
        now: SystemTime,
        random: &mut Random,
        mut before_remove: impl FnMut(&Path, &mut Random),
    ) -> Vec<String> {
        let names = files::names(root).unwrap_or_default().into_iter().flatten();
        let mut names: Vec<String> = names.filter(|name| self.matches(name)).collect();
        names.retain(|name| self.remove_if_stale(&root.join(name), now, random, &mut before_remove));
        names
    }

    pub fn remove_if_stale(
        &self,
        path: &Path,
        now: SystemTime,
        random: &mut Random,
        mut before_remove: impl FnMut(&Path, &mut Random),
    ) -> bool {
        let Some(name) = path.file_name().and_then(|name| name.to_str()) else { return false };
        if !self.matches(name) || active().contains(name) {
            return false;
        }
        let Ok(info) = files::info(path, "stat") else { return false };
        let is_stale = match info.kind {
            Kind::File => self.includes_files && Lock::is_free(path),
            Kind::Folder => is_unlocked_or_expired(path, &info, now),
            Kind::Other => false,
        };
        if !is_stale || !self.is_owned(path, &info, random) {
            return false;
        }
        if info.kind == Kind::File {
            return files::remove(path).is_ok();
        }
        before_remove(path, random);
        files::remove_folder(path)
    }

    fn is_owned(&self, path: &Path, info: &Info, random: &mut Random) -> bool {
        let (Some(root), Ok(name)) = (path.parent(), self.new_name(random)) else { return false };
        Owner::of_new_files_in(root, &name).owns(info)
    }
}

fn is_unlocked_or_expired(folder: &Path, info: &Info, now: SystemTime) -> bool {
    let lock = folder.join(LOCK_NAME);
    match files::info(&lock, "stat") {
        Ok(info) => info.kind == Kind::File && Lock::is_free(&lock),
        Err(Error::Io { code: files::NOT_FOUND, .. }) => now.duration_since(info.modified).is_ok_and(|age| age > GRACE),
        Err(_) => false,
    }
}

fn active() -> MutexGuard<'static, BTreeSet<String>> {
    ACTIVE.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Temporary {
    pub fn remove_lock(&mut self) -> Result<(), Error> {
        self.lock.remove_file(&self.path.join(LOCK_NAME))
    }

    pub fn keep(&mut self) {
        self.is_kept = true;
    }
}

impl Drop for Temporary {
    fn drop(&mut self) {
        if !self.is_kept {
            self.lock.discard(&self.path);
        }
        active().remove(&self.name);
    }
}

#[cfg(test)]
mod tests {
    use super::Pattern;

    #[test]
    fn a_new_name_is_recognized() {
        let pattern = Pattern {
            prefix: "staging-",
            suffix: ".partial",
            is_private: true,
            includes_files: false,
            hides_lock_errors: true,
        };
        let name = pattern.new_name(&mut |id| {
            id.fill(0xab);
            Ok(())
        });
        assert_eq!(name.as_deref(), Ok("staging-ABABABAB-ABAB-4BAB-ABAB-ABABABABABAB.partial"));
        assert!(name.is_ok_and(|name| pattern.matches(&name)));
    }
}
