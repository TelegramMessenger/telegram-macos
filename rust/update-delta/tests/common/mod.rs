use std::io::Write;
use update_delta::{DeltaArchive, DeltaFailure, DeltaLimits, Style};

pub const HASH: &str = "a116c9ed46d6207734a43317d30fd88f52ac8634c37d904bbf4e41d865f90475";

pub fn digest(style: Style, input: &[u8]) -> [u8; 32] {
    if style != Style::Sha256 || input != b"plain" {
        return [0; 32];
    }
    std::array::from_fn(|i| u8::from_str_radix(&HASH[i * 2..i * 2 + 2], 16).unwrap())
}

pub fn no_inflate(_: &[u8], _: usize, _: &mut dyn Write) -> bool {
    false
}

pub fn file(name: &str, extra: &str) -> String {
    format!("<file><name>{name}</name><type>file</type>{extra}</file>")
}

pub fn table(files: &str) -> String {
    let h = "a".repeat(40);
    format!(
        "<xar><subdoc subdoc_name='binary-delta-attributes'><major-version>2</major-version><before-tree-sha1>{h}</before-tree-sha1><after-tree-sha1>{h}</after-tree-sha1></subdoc><toc>{files}</toc></xar>"
    )
}

pub struct Fixture {
    pub archive: Vec<u8>,
    pub xml: Vec<u8>,
    packed: Vec<u8>,
}

impl Fixture {
    pub fn new(xml: &[u8], heap: &[u8]) -> Self {
        let mut packed = vec![120, 1];
        let mut blocks = xml.chunks(65535).peekable();
        while let Some(block) = blocks.next() {
            let n = block.len() as u16;
            packed.push(blocks.peek().is_none() as u8);
            packed.extend(n.to_le_bytes());
            packed.extend((!n).to_le_bytes());
            packed.extend(block);
        }
        let (mut a, mut b) = (1u32, 0u32);
        for &x in xml {
            a = (a + u32::from(x)) % 65521;
            b = (b + a) % 65521
        }
        packed.extend((b << 16 | a).to_be_bytes());
        let mut archive = b"xar!\x00\x1c\x00\x01".to_vec();
        archive.extend((packed.len() as u64).to_be_bytes());
        archive.extend((xml.len() as u64).to_be_bytes());
        archive.extend([0; 4]);
        archive.extend(&packed);
        archive.extend(heap);
        Self {
            archive,
            xml: xml.to_vec(),
            packed,
        }
    }

    pub fn open<'a>(
        &self,
        input: &'a [u8],
        limits: DeltaLimits,
    ) -> Result<DeltaArchive<'a>, DeltaFailure> {
        DeltaArchive::open(input, limits, |packed, _, sink| {
            packed.starts_with(&self.packed) && sink.write_all(&self.xml).is_ok()
        })
    }
}
