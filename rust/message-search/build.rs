#![forbid(unsafe_code)]

mod decompositions {
    include!("../characters/src/decompositions.rs");
}

use std::collections::BTreeMap;
use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=../characters/src/decompositions.rs");
    let mut composed = BTreeMap::new();
    for &(code, parts) in &decompositions::DECOMPOSITIONS {
        if parts.chars().count() > 1 && !excluded(code) {
            composed.entry(parts).or_insert(char::from_u32(code).unwrap());
        }
    }
    let mut pairs = Vec::new();
    for (&parts, &result) in &composed {
        let (end, mark) = parts.char_indices().next_back().unwrap();
        let base = &parts[..end];
        let starter = composed.get(base).copied().unwrap_or_else(|| {
            assert_eq!(base.chars().count(), 1);
            base.chars().next().unwrap()
        });
        pairs.push(((starter, mark), result));
    }
    pairs.sort_unstable();
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let mut check = [0u8; 65536 / 8];
    let mut mark = |code: u32| {
        if let Some(byte) = check.get_mut(code as usize / 8) {
            *byte |= 1 << (code % 8);
        }
    };
    for c in '\0'..='\u{ffff}' {
        if telegram_characters::combining_class(c) != 0 {
            mark(c as u32);
        }
    }
    for code in 0x1161..=0x11c2 {
        mark(code);
    }
    for &((_, second), _) in &pairs {
        mark(second as u32);
    }
    for &(code, parts) in &decompositions::DECOMPOSITIONS {
        if composed.get(parts).copied() != char::from_u32(code) {
            mark(code);
        }
    }
    fs::write(out.join("normalization.bin"), check).unwrap();
    fs::write(out.join("pairs.rs"), format!("&{pairs:?}")).unwrap();
}

fn excluded(code: u32) -> bool {
    matches!(code,
        0x344 | 0x958..=0x95f | 0x9dc..=0x9dd | 0x9df | 0xa33 | 0xa36 | 0xa59..=0xa5b | 0xa5e |
        0xb5c..=0xb5d | 0xf43 | 0xf4d | 0xf52 | 0xf57 | 0xf5c | 0xf69 | 0xf73 | 0xf75..=0xf76 |
        0xf78 | 0xf81 | 0xf93 | 0xf9d | 0xfa2 | 0xfa7 | 0xfac | 0xfb9 | 0x2adc |
        0xfb1d..=0xfb4e | 0x1d15e..=0x1d164 | 0x1d1bb..=0x1d1c0)
}
