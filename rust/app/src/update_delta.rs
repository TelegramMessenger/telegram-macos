use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::{Arc, Mutex};
use update_delta::{BinaryPatch, Bzip2Decoder, Data, DeltaLimits, DeltaTable, Encoding, Entry, Kind, Style, read_bzip2};

type Patch = Mutex<BinaryPatch<'static, Arc<[u8]>>>;
type Decoder = Mutex<Option<Bzip2Decoder<'static, Vec<u8>>>>;

border! {
    answer telegram_update_delta_table = table;
    answer telegram_update_delta_patch = patch;
    answer telegram_update_delta_bzip2_open = bzip2_open;
}

border! {
    fill telegram_update_delta_patch_read = patch_read;
    fill telegram_update_delta_bzip2 = bzip2;
    fill telegram_update_delta_bzip2_read = bzip2_read;
    fill telegram_update_delta_bzip2_finish = bzip2_finish;
}

fn from(start: u64, input: &[u8]) -> Option<&[u8]> {
    input.get(usize::try_from(start).ok()?..)
}

fn put_bytes(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend((bytes.len() as u32).to_le_bytes());
    out.extend(bytes);
}

fn put_number(out: &mut Vec<u8>, number: Option<u16>) {
    out.push(number.is_some().into());
    out.extend(number.iter().flat_map(|number| number.to_le_bytes()));
}

fn put_checksum(out: &mut Vec<u8>, (style, bytes): (Style, &[u8])) {
    out.push(match style {
        Style::Sha1 => 0,
        Style::Sha256 => 1,
        Style::Sha512 => 2,
    });
    out.extend(bytes);
}

fn put_data(out: &mut Vec<u8>, data: &Data) {
    for number in [data.range.start, data.range.end, data.size] {
        out.extend((number as u64).to_le_bytes());
    }
    out.push(match data.encoding {
        Encoding::Stored => 0,
        Encoding::Bzip2 => 1,
        Encoding::Zlib => 2,
    });
    put_checksum(out, data.extracted);
    out.push(data.archived.is_some().into());
    if let Some(checksum) = data.archived {
        put_checksum(out, checksum);
    }
}

fn put_entry(out: &mut Vec<u8>, entry: &Entry) {
    put_bytes(out, entry.path());
    out.push(match entry.kind {
        Kind::File => 0,
        Kind::Folder => 1,
        Kind::Link => 2,
    });
    out.push(u8::from(entry.removes()) | u8::from(entry.extracts()) << 1 | u8::from(entry.patches()) << 2);
    put_number(out, entry.mode());
    out.push(entry.target().is_some().into());
    if let Some(target) = entry.target() {
        put_bytes(out, target);
    }
    let data = entry.data();
    out.push(data.is_some().into());
    if let Some(data) = data {
        put_data(out, &data);
    }
    put_number(out, entry.permissions());
}

fn table(heap: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (limits, xml) = input.split_first_chunk::<40>()?;
        let mut limits = limits.as_chunks::<8>().0.iter().map(|limit| u64::from_le_bytes(*limit));
        let mut limit = || usize::try_from(limits.next()?).ok();
        let limits = DeltaLimits {
            entries: limit()?,
            table_bytes: limit()?,
            file_bytes: limit()?,
            path_bytes: limit()?,
            name_bytes: limit()?,
        };
        let table = match DeltaTable::read(xml, usize::try_from(heap).ok()?, limits) {
            Ok(table) => table,
            Err(failure) => return Some([&[0], failure.0.as_slice()].concat()),
        };
        let mut out = vec![1];
        out.extend(table.before);
        out.extend(table.after);
        out.extend((table.entries().len() as u32).to_le_bytes());
        table.entries().for_each(|entry| put_entry(&mut out, &entry));
        Some(out)
    })
}

fn patch(maximum: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |patch: &Patch| patch.lock().map_or(0, |patch| patch.new_size()),
        || Some(Mutex::new(BinaryPatch::owned(input, usize::try_from(maximum).ok()?).ok()?)),
    )
}

fn patch_read(id: u64, old: &[u8], output: &mut [u8]) -> bool {
    let Some(patch) = find::<Patch>(id) else {
        return false;
    };
    patch.lock().is_ok_and(|mut patch| patch.read(old, output).is_ok())
}

fn bzip2(start: u64, input: &[u8], output: &mut [u8]) -> bool {
    from(start, input).is_some_and(|input| read_bzip2(input, output))
}

fn bzip2_open(start: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Decoder| 0,
        || Some(Mutex::new(Some(Bzip2Decoder::new(from(start, input)?.to_vec()).ok()?))),
    )
}

fn bzip2_read(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(decoder) = find::<Decoder>(id) else {
        return false;
    };
    let Ok(mut decoder) = decoder.lock() else {
        return false;
    };
    decoder.as_mut().is_some_and(|decoder| decoder.read_exact(output).is_ok())
}

fn bzip2_finish(id: u64, _: &[u8], _: &mut [u8]) -> bool {
    let Some(decoder) = find::<Decoder>(id) else {
        return false;
    };
    let Ok(mut decoder) = decoder.lock() else {
        return false;
    };
    decoder.take().is_some_and(|decoder| decoder.finish().is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    fn limits(limits: [u64; 5]) -> Vec<u8> {
        limits.iter().flat_map(|limit| limit.to_le_bytes()).collect()
    }

    #[test]
    fn a_table_or_its_failure() {
        let hash = "a".repeat(40);
        let xml = format!(
            "<xar><subdoc subdoc_name='binary-delta-attributes'><major-version>2</major-version><before-tree-sha1>{hash}</before-tree-sha1><after-tree-sha1>{hash}</after-tree-sha1></subdoc><toc><file><name>a</name><type>file</type><delete/></file></toc></xar>"
        );
        let ask = |entries: u64, xml: &str| {
            let input = [limits([entries, 1 << 20, 1 << 20, 1024, 255]), xml.into()].concat();
            let answer = id(table(0, &input)).unwrap();
            find::<Vec<u8>>(answer).unwrap().to_vec()
        };
        let answer = ask(1, &xml);
        assert_eq!(answer[..81], [&[1][..], hash.as_bytes(), hash.as_bytes()].concat());
        assert_eq!(answer[81..], [1, 0, 0, 0, 1, 0, 0, 0, b'a', 0, 1, 0, 0, 0, 0]);
        assert_eq!(ask(0, &xml), b"\0the delta has too many entries");
        assert_eq!(ask(1, "<xar>"), b"\0the delta's table of contents is malformed");
        assert_eq!(id(table(0, &[0; 39])), None);
    }

    #[test]
    fn a_patch_in_parts() {
        let number = u64::to_le_bytes;
        let numbers = [24, 3, 5, 3, 2, 0].map(number).concat();
        let input = [b"BSDIFN40", numbers.as_slice(), &[0, 1, 0], b"xy"].concat();
        assert_eq!(id(patch(4, &input)), None);
        let handle = id(patch(5, &input)).unwrap();
        let mut output = [0; 5];
        for part in output.chunks_mut(2) {
            assert!(patch_read(handle, b"abc", part));
        }
        assert_eq!(&output, b"accxy");
        assert!(!patch_read(handle, b"abc", &mut [0]));
        assert!(!patch_read(u64::MAX, b"abc", &mut [0]));
    }

    #[test]
    fn a_stream_whole_and_in_parts() {
        const HELLO: &[u8] = b"??\x42\x5a\x68\x39\x31\x41\x59\x26\x53\x59\xc1\xc0\x80\xe2\x00\x00\x01\x41\x00\x00\x10\x02\x44\xa0\x00\x30\xcd\x00\xc3\x46\x29\x97\x17\x72\x45\x38\x50\x90\xc1\xc0\x80\xe2";
        let mut output = [0; 6];
        assert!(bzip2(2, HELLO, &mut output));
        assert_eq!(&output, b"hello\n");
        assert!(!bzip2(2, HELLO, &mut [0; 5]));
        assert!(!bzip2(u64::MAX, HELLO, &mut output));
        assert_eq!(id(bzip2_open(0, HELLO)), None);
        assert_eq!(id(bzip2_open(99, HELLO)), None);
        let handle = id(bzip2_open(2, HELLO)).unwrap();
        let mut output = [0; 6];
        for part in output.chunks_mut(4) {
            assert!(bzip2_read(handle, &[], part));
        }
        assert_eq!(&output, b"hello\n");
        assert!(bzip2_finish(handle, &[], &mut []));
        assert!(!bzip2_finish(handle, &[], &mut []));
        assert!(!bzip2_read(handle, &[], &mut [0]));
    }
}
