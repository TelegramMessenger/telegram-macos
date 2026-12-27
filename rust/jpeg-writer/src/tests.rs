use crate::{
    scan::{Scan, huffman},
    stream::Writer,
    transform::Block,
};

#[test]
fn longest_run() {
    let empty = Block { dc: 0, levels: [0; 64], present: [0; 3] };
    let mut scans = [Scan::new(), Scan::new()];
    for _ in 0..40000 {
        scans[0].first(&empty, 1, 63, 1);
        scans[1].refine(&empty, 0);
    }
    for scan in scans {
        let mut file = Vec::new();
        scan.write(&mut file, &[], 0x10);
        let mut expected = vec![0x10, 1, 1];
        expected.extend([0; 14]);
        expected.extend([0xc0, 0xe0]);
        assert_eq!(&file[4..23], expected);
        assert_eq!(&file[27..], [0xbf, 255, 0, 0x62, 0x0f]);
    }
}

#[test]
fn stuffed_words_and_tail() {
    let mut file = Vec::new();
    let mut writer = Writer::default();
    for n in [16, 16, 16, 9] {
        writer.put(&mut file, 0, (1 << n) - 1, n)
    }
    writer.finish(&mut file);
    assert_eq!(file, [255, 0].repeat(8));
}

#[test]
fn depth_limited_tables() {
    let mut counts = vec![1u64, 1];
    while counts.len() < 60 {
        let n = counts.len();
        counts.push(counts[n - 1] + counts[n - 2]);
    }
    let mut expected = vec![7, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 1];
    expected.extend([
        28, 29, 26, 27, 24, 25, 22, 23, 20, 21, 18, 19, 16, 17, 14, 15, 12, 13, 10, 11, 8, 9, 6, 7, 4, 5, 0, 2, 3, 1,
    ]);
    assert_eq!(huffman(&counts[..30], 7), expected);
    let table = huffman(&counts, 0);
    assert_eq!(table.len(), 77);
    let used: usize = (1..=16).map(|i| (table[i] as usize) << (16 - i)).sum();
    assert!(used < 1 << 16);
}
