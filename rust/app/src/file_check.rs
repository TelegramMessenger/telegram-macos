use loom_bridge::border;
use std::fs::{self, File};
use std::io::ErrorKind;

border! {
    fill telegram_file_check = check;
}

pub fn check(_: u64, path: &[u8], output: &mut [u8]) -> bool {
    let Some((size, is_folder)) = std::str::from_utf8(path).ok().and_then(readable) else {
        return false;
    };
    let Some(output) = output.get_mut(..9) else {
        return false;
    };
    output[0] = u8::from(is_folder);
    output[1..].copy_from_slice(&size.to_le_bytes());
    true
}

fn readable(path: &str) -> Option<(u64, bool)> {
    let facts = fs::metadata(path).ok()?;
    let opened = if facts.is_dir() {
        fs::read_dir(path).map(drop)
    } else if facts.is_file() {
        File::open(path).map(drop)
    } else {
        Err(ErrorKind::Unsupported.into())
    };
    opened.ok().map(|()| (facts.len(), facts.is_dir()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn look(path: &Path) -> Option<(u64, bool)> {
        let mut out = [0; 9];
        check(0, path.to_str()?.as_bytes(), &mut out)
            .then(|| (u64::from_le_bytes(out[1..].try_into().unwrap()), out[0] == 1))
    }

    #[test]
    fn only_a_file_or_folder_that_opens_is_taken() {
        let root = std::env::temp_dir().join(format!("file-check-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let file = root.join("файл 1.txt");
        fs::write(&file, [1, 2, 3]).unwrap();
        assert_eq!(look(&file), Some((3, false)));
        assert_eq!(look(&root).map(|found| found.1), Some(true));
        assert_eq!(look(&root.join("gone")), None);
        assert_eq!(look(Path::new("")), None);
        assert!(!check(0, &[0xFF], &mut [0; 9]));
        assert!(!check(0, file.to_str().unwrap().as_bytes(), &mut [0; 8]));
        #[cfg(unix)]
        {
            use std::os::unix::fs::{symlink, PermissionsExt};
            let (link, lost, locked) = (root.join("link"), root.join("lost"), root.join("locked"));
            symlink(&file, &link).unwrap();
            symlink(root.join("gone"), &lost).unwrap();
            fs::write(&locked, [1]).unwrap();
            fs::set_permissions(&locked, fs::Permissions::from_mode(0)).unwrap();
            assert_eq!(look(&link), Some((3, false)));
            assert_eq!(look(&lost), None);
            assert_eq!(look(Path::new("/dev/null")), None);
            assert_eq!(look(&locked).is_some(), File::open(&locked).is_ok());
        }
        fs::remove_dir_all(&root).unwrap();
    }
}
