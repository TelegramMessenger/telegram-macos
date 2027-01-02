use telegram_studio_snapshot::{allowed_path, decode};

fn snapshot(path: &str, data: &[u8]) -> Vec<u8> {
    let mut bytes = b"bplist00".to_vec();
    let mut starts = vec![bytes.len()];
    bytes.extend([0xd1, 1, 2]);
    starts.push(bytes.len());
    bytes.extend([0x5f, 0x10, path.len() as u8]);
    bytes.extend(path.as_bytes());
    starts.push(bytes.len());
    bytes.push(0x40 | data.len() as u8);
    bytes.extend(data);
    let table = bytes.len() as u64;
    bytes.extend(starts.iter().map(|&start| start as u8));
    bytes.extend([0, 0, 0, 0, 0, 0, 1, 1]);
    for word in [3, 0, table] {
        bytes.extend(word.to_be_bytes());
    }
    bytes
}

#[test]
fn a_saved_file_is_read_back() {
    let bytes = snapshot("documents/main.loom", b"text");
    let files = decode(&bytes).unwrap();
    assert_eq!(files.into_iter().collect::<Vec<_>>(), [("documents/main.loom", &b"text"[..])]);
}

#[test]
fn a_foreign_path_or_a_cut_file_is_refused() {
    assert!(decode(&snapshot("documents/../plugin.json", b"")).is_none());
    assert!(decode(&snapshot("../plugin.json", b"")).is_none());
    let bytes = snapshot("plugin.json", b"{}");
    assert!(decode(&bytes).is_some());
    for length in 0..bytes.len() {
        assert!(decode(&bytes[..length]).is_none(), "{length}");
    }
}

fn pair(files: &[(&str, &[u8])]) -> Vec<u8> {
    let count = files.len() as u8;
    let mut objects = vec![[vec![0xd0 | count], (1..=2 * count).collect()].concat()];
    for (name, _) in files {
        objects.push([&[0x5f, 0x10, name.len() as u8], name.as_bytes()].concat());
    }
    for (_, data) in files {
        objects.push([&[0x4f, 0x10, data.len() as u8], *data].concat());
    }
    let mut bytes = b"bplist00".to_vec();
    let mut starts = Vec::new();
    for object in &objects {
        starts.push(bytes.len() as u8);
        bytes.extend(object);
    }
    let table = bytes.len() as u64;
    bytes.extend(starts);
    bytes.extend([0, 0, 0, 0, 0, 0, 1, 1]);
    for word in [objects.len() as u64, 0, table] {
        bytes.extend(word.to_be_bytes());
    }
    bytes
}

#[test]
fn every_cut_and_changed_byte_is_refused_or_read_the_same_again() {
    let bytes = pair(&[("documents/main.loom", b"Text(1)"), ("plugin.json", &[3, 4, 5])]);
    assert_eq!(decode(&bytes).map(|files| files.len()), Some(2));
    for end in 0..bytes.len() {
        assert!(decode(&bytes[..end]).is_none(), "{end}");
    }
    for index in 0..bytes.len() {
        for byte in [0, 127, 128, 255] {
            let mut changed = bytes.clone();
            changed[index] = byte;
            if let Some(files) = decode(&changed) {
                let files: Vec<_> = files.into_iter().collect();
                let again = pair(&files);
                let read = decode(&again).map(|files| files.into_iter().collect::<Vec<_>>());
                assert_eq!(read, Some(files), "{index} {byte}");
            }
        }
    }
}

#[test]
fn paths_of_a_studio() {
    for path in ["plugin.json", "documents/a/b/c.loom", "l10n/en.json", "tests/a.mock.json", "assets/A.PNG"] {
        assert!(allowed_path(path), "{path}");
    }
    for path in ["", ".a", "documents/a.test.loom", "l10n/a/en.json", "assets/a.gif", "assets/png", "a/b/c/d/e"] {
        assert!(!allowed_path(path), "{path}");
    }
}

fn object(kind: u8, content: &[u8], count: usize) -> Vec<u8> {
    let mut bytes = vec![kind << 4 | 15, 0x12];
    bytes.extend((count as u32).to_be_bytes());
    bytes.extend(content);
    bytes
}

fn saved(names: &[String], data: &[u8], spare: &[u8], extra_starts: &[usize]) -> Vec<u8> {
    let count = names.len();
    let value = count as u16 + 1;
    let mut references: Vec<u8> = (1..=count as u16).flat_map(u16::to_be_bytes).collect();
    references.extend((0..count).flat_map(|_| value.to_be_bytes()));
    let mut objects = vec![object(13, &references, count)];
    objects.extend(names.iter().map(|name| object(5, name.as_bytes(), name.len())));
    let mut last = object(4, data, data.len());
    last.extend(spare);
    objects.push(last);
    let mut bytes = b"bplist00".to_vec();
    let mut starts = Vec::new();
    for object in objects {
        starts.push(bytes.len());
        bytes.extend(object);
    }
    let extra: Vec<usize> = extra_starts.iter().map(|&index| starts[index]).collect();
    starts.extend(extra);
    let table = bytes.len() as u64;
    bytes.extend(starts.iter().flat_map(|&start| (start as u32).to_be_bytes()));
    bytes.extend([0, 0, 0, 0, 0, 0, 4, 2]);
    for word in [starts.len() as u64, 0, table] {
        bytes.extend(word.to_be_bytes());
    }
    bytes
}

fn names(count: usize, folder: &str, extension: &str) -> Vec<String> {
    (0..count).map(|index| format!("{folder}/{index}.{extension}")).collect()
}

#[test]
fn every_limit_of_a_snapshot_holds() {
    let one = [String::from("plugin.json")];
    assert!(decode(&saved(&one, b"{}", b"", &[])).is_some());
    assert!(decode(&saved(&one, b"{}", b"\0", &[])).is_none(), "a byte after the data");
    assert!(decode(&saved(&one, b"{}", b"", &[1])).is_none(), "two objects at one place");
    assert!(decode(&saved(&one, &vec![0; 128 * 1024], b"", &[])).is_some());
    assert!(decode(&saved(&one, &vec![0; 128 * 1024 + 1], b"", &[])).is_none());
    let asset = vec![0; 4 << 20];
    assert!(decode(&saved(&names(4, "assets", "png"), &asset, b"", &[])).is_some(), "16 MiB together");
    assert!(decode(&saved(&names(5, "assets", "png"), &asset, b"", &[])).is_none());
    assert!(decode(&saved(&names(1, "assets", "png"), &vec![0; (4 << 20) + 1], b"", &[])).is_none());
    let many = names(192, "documents", "loom");
    assert_eq!(decode(&saved(&many, b"", b"", &[])).map(|files| files.len()), Some(192));
    assert!(decode(&saved(&names(193, "documents", "loom"), b"", b"", &[])).is_none());
    let mut bytes = saved(&many, b"", b"x", &[]);
    assert!(decode(&bytes).is_none());
    bytes = saved(&many, b"", b"", &[0]);
    assert!(decode(&bytes).is_none(), "386 objects");
    for path in ["documents/a./b.loom", "documents/a.mock.loom", "documents/a.loom.", "tests/a.loom"] {
        assert!(!allowed_path(path), "{path}");
    }
}
