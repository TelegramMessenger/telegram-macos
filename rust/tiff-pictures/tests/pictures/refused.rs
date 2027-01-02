use crate::writer::Writer;
use crate::{opens, pixels, stops};
use telegram_tiff_pictures::TiffPicture;

type Fields<'a> = &'a [(u16, &'a [i64])];

fn assert_refused(plain: &Writer, cases: &[Fields]) {
    for fields in cases {
        assert!(!opens(&plain.clone().with_all(fields).file()), "{fields:?}");
    }
}

#[test]
fn unsupported_and_oversized_files_are_refused() {
    let plain = Writer::gray(4, &[9; 16]);
    assert!(pixels(&plain.file()).is_some());
    assert!(stops(&plain.file(), 4, 4, 2));
    let refused: [Fields; 25] = [
        &[(256, &[0])],
        &[(257, &[65537])],
        &[(256, &[65536]), (257, &[65536])],
        &[(258, &[10])],
        &[(258, &[14])],
        &[(258, &[24])],
        &[(258, &[32]), (339, &[2])],
        &[(259, &[2])],
        &[(259, &[6])],
        &[(259, &[50000])],
        &[(262, &[8])],
        &[(262, &[6])],
        &[(262, &[4])],
        &[(262, &[3])],
        &[(277, &[0])],
        &[(277, &[9])],
        &[(278, &[0])],
        &[(284, &[3])],
        &[(339, &[3])],
        &[(259, &[5]), (317, &[3])],
        &[(259, &[5]), (317, &[2]), (258, &[4])],
        &[(259, &[4])],
        &[(322, &[15]), (323, &[16])],
        &[(322, &[16])],
        &[(322, &[65536]), (323, &[65536])],
    ];
    for fields in refused.into_iter().chain([&[(322, &[65536][..]), (323, &[16]), (257, &[65536])][..]]) {
        assert_eq!(pixels(&plain.clone().with_all(fields).file()), None, "{fields:?}");
    }
    for tag in [256, 257, 262] {
        assert_eq!(pixels(&plain.clone().without(tag).file()), None, "{tag}");
    }
    let huge = Writer::gray(10000, &[0; 10000]);
    let huge = huge.with_all(&[(257, &[10000]), (258, &[16; 4]), (262, &[2]), (277, &[4])]);
    assert_eq!(pixels(&huge.file()), None);
    let shared = Writer::new(4, 8, vec![vec![0; 400]]);
    let shared = shared.with_all(&[(259, &[5]), (278, &[1]), (273, &[8; 8]), (279, &[400; 8])]);
    assert_eq!(pixels(&shared.file()), None);
}

#[test]
fn the_memory_of_a_picture_counts_every_copy() {
    let bytes = |file: &[u8]| TiffPicture::new(file, 0).expect("a picture").reserved_bytes();
    let tiled = Writer::gray(16, &[9; 256]).with(322, &[16]).with(323, &[16]);
    let plain = bytes(&tiled.file());
    let reversed = tiled.with(266, &[2]);
    assert_eq!(bytes(&reversed.file()), plain + 256);
    for (compression, copies) in [(32773, 1), (5, 2)] {
        let file = reversed.clone().with(259, &[compression]).file();
        assert_eq!(bytes(&file), plain + file.len() + 256 * copies, "{compression}");
    }
}

#[test]
fn unsupported_floats_and_words_are_refused() {
    let plain = Writer::new(4, 2, vec![vec![0; 96]]).samples(32, 3, 2);
    let floats: &[i64] = &[3; 3];
    let whole: &[i64] = &[1; 3];
    assert_refused(
        &plain,
        &[
            &[(258, &[8; 3]), (339, floats)],
            &[(258, &[24; 3]), (339, floats)],
            &[(258, &[64; 3]), (339, floats)],
            &[(262, &[3]), (277, &[1]), (258, &[32]), (339, &[3])],
            &[(262, &[6]), (339, floats)],
            &[(262, &[8]), (339, floats)],
            &[(262, &[9]), (339, floats)],
            &[(262, &[8]), (258, &[16; 3]), (339, floats)],
            &[(262, &[8]), (339, whole)],
            &[(262, &[9]), (339, whole)],
            &[(259, &[7]), (339, floats)],
            &[(259, &[8]), (317, &[2]), (339, floats)],
            &[(259, &[8]), (317, &[3]), (339, whole)],
            &[(259, &[8]), (317, &[4]), (339, floats)],
            &[(339, &[3, 1, 3])],
            &[(339, &[2, 2, 2])],
            &[(256, &[10000]), (257, &[10000]), (339, floats)],
            &[
                (256, &[1024]),
                (257, &[1]),
                (277, &[8]),
                (258, &[32; 8]),
                (322, &[1024]),
                (323, &[65536]),
                (339, &[3; 8]),
            ],
        ],
    );
}

#[test]
fn unsupported_ycbcr_is_refused() {
    let plain = Writer::new(4, 4, vec![vec![0; 48]]).samples(8, 3, 6);
    assert_refused(
        &plain,
        &[
            &[(258, &[16; 3])],
            &[(277, &[1]), (258, &[8])],
            &[(277, &[4]), (258, &[8; 4])],
            &[(259, &[3])],
            &[(259, &[4])],
            &[(259, &[8]), (317, &[2]), (530, &[2, 2])],
            &[(259, &[8]), (317, &[3]), (530, &[1, 1])],
            &[(530, &[0, 0])],
            &[(530, &[3, 1])],
            &[(530, &[1, 2])],
            &[(530, &[2, 4])],
            &[(530, &[8, 1])],
            &[(530, &[2])],
            &[(529, &[299, 1000, 0, 1000, 114, 1000])],
            &[(529, &[299, 0, 587, 1000, 114, 1000])],
            &[(529, &[299, 1000, 587, 1000])],
            &[(532, &[255, 1, 0, 1, 128, 1, 255, 1, 128, 1, 255, 1])],
            &[(532, &[0, 0, 255, 1, 128, 1, 255, 1, 128, 1, 255, 1])],
            &[(532, &[0, 1, 255, 1])],
            &[(278, &[3]), (530, &[2, 2])],
        ],
    );
}
