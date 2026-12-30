fn next(s: &mut u64) -> u64 {
    *s ^= *s << 13;
    *s ^= *s >> 7;
    *s ^= *s << 17;
    *s
}
fn start(out: &mut Vec<u8>, n: usize) {
    out.extend(std::iter::repeat_n(0, n));
    out.push(1);
}
pub fn cases() -> Vec<Vec<u8>> {
    let mut out = vec![
        vec![],
        vec![0],
        vec![0, 0],
        vec![0, 0, 1],
        vec![0, 0, 1, 0, 0],
        vec![1, 2, 3],
        vec![0, 0, 1, 0, 0, 1],
        vec![0, 0, 0, 1, 0, 0, 1, 0, 0, 0],
        vec![0, 0, 1, 0x65, 0, 0, 3, 1, 0, 0],
    ];
    let mut s = 0x9e3779b97f4a7c15;
    for i in 0..12000 {
        let mut x = Vec::new();
        if i % 3 == 0 {
            for _ in 0..(i % 7) {
                x.push(next(&mut s) as u8)
            }
        }
        for _ in 0..(i % 12) {
            start(&mut x, (next(&mut s) % 7) as usize);
            let kind = if i % 3 == 0 {
                [7, 8, 9, 5, 1, 6, 0, 31][next(&mut s) as usize % 8]
            } else {
                next(&mut s) as u8 & 31
            };
            x.push(kind | ((next(&mut s) as u8) & 0xe0));
            for _ in 0..(next(&mut s) % 23) {
                let b = next(&mut s);
                x.push(if b.is_multiple_of(3) {
                    0
                } else if b.is_multiple_of(5) {
                    1
                } else {
                    b as u8
                });
            }
        }
        if i % 4 == 0 {
            x.extend(std::iter::repeat_n(0, i % 9));
        }
        if i % 5 == 0 && !x.is_empty() {
            let p = (next(&mut s) % (x.len() as u64)) as usize;
            x.truncate(p);
        }
        out.push(x);
    }
    for profile in 0..=255u8 {
        for sps_size in [4usize, 5, 9] {
            let mut x = Vec::new();
            start(&mut x, 2);
            x.extend([0x67, profile, 0x30, 0x40]);
            x.extend(std::iter::repeat_n(0x44, sps_size - 4));
            start(&mut x, 3);
            x.extend([0x68, 0x55]);
            start(&mut x, 2);
            x.extend([0x65, 0x99, 0, 0, 3, 1]);
            out.push(x);
        }
    }
    for a in [65534, 65535, 65536] {
        for b in [1, 65535, 65536] {
            let mut x = Vec::new();
            start(&mut x, 2);
            x.extend([0x67, 100, 0x30, 0x40]);
            x.extend(std::iter::repeat_n(0x44, a - 4));
            start(&mut x, 3);
            x.push(0x68);
            x.extend(std::iter::repeat_n(0x66, b - 1));
            out.push(x);
        }
    }
    out
}
pub fn block_edges() -> Vec<Vec<u8>> {
    let mut out = Vec::new();
    for prefix in 0..=17 {
        for zeros in 0..=17 {
            for tail in 0..=9 {
                let mut x = vec![0x47; prefix];
                start(&mut x, zeros);
                x.extend([0x67, 100, 0x24, 0x12, 0x47, 0x01, 0x00, 0x03, 0x01]);
                start(&mut x, 2);
                x.extend([0x68, 0x47, 0x01]);
                start(&mut x, 3);
                x.extend([0x65, 0x01, 0x00, 0x00, 0x03, 0x01, 0x47]);
                x.extend(std::iter::repeat_n(0, tail));
                out.push(x);
            }
        }
    }
    out
}
