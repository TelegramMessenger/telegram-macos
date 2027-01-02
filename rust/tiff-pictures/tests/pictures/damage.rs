use crate::writer::{Writer, lzw, predicted_floats, zlib};
use crate::{draw, random};
use telegram_tiff_pictures::TiffPicture;

fn files() -> [Vec<u8>; 5] {
    let floats = Writer::new(4, 2, vec![zlib(&predicted_floats(&[0.4; 24], 32, 3))]).floats(32, 3, 2);
    let halves = Writer::new(4, 2, vec![lzw(&predicted_floats(&[0.5; 32], 16, 4))]).floats(16, 4, 2);
    let words = Writer::new(4, 2, vec![zlib(&[0x20; 96])]).samples(32, 3, 2).with(339, &[1; 3]);
    let chunky = vec![zlib(&[76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21])];
    let planes = vec![zlib(&[76, 120, 150, 100, 180, 220, 50, 200]), zlib(&[85, 44]), zlib(&[255, 21])];
    let ycbcr = |cells| Writer::new(4, 2, cells).samples(8, 3, 6).with(259, &[8]).with(530, &[2, 2]);
    [
        floats.with(259, &[8]).with(317, &[3]),
        halves.with_all(&[(259, &[5]), (317, &[3]), (338, &[1])]),
        words.with(259, &[8]).with(317, &[2]),
        ycbcr(chunky),
        ycbcr(planes).with(284, &[2]).with(317, &[2]),
    ]
    .map(|writer| writer.file())
}

#[test]
fn damaged_floats_words_and_ycbcr_never_stop_the_reader() {
    let (files, mut next, mut drawn) = (files(), random(42), 0);
    for _ in 0..600 {
        let mut file = files[next(files.len())].clone();
        for _ in 0..=next(4) {
            let place = next(file.len());
            let values = [0, 1, 0x7f, 0x80, 0xff, next(256) as u8];
            file[place] = values[next(6)];
        }
        if next(6) == 0 && file.len() > 8 {
            file.truncate(file.len() - next(file.len() - 8) - 1);
        }
        let Some(picture) = TiffPicture::new(&file, 0).filter(|picture| picture.width * picture.height <= 4096) else {
            continue;
        };
        let (width, height) = (1 + next(picture.width), 1 + next(picture.height));
        if let Some(pixels) = draw(&file, 0, Some((width, height)), false, &|_, _, _| None) {
            assert_eq!(pixels.len(), width * height * 4);
            drawn += 1;
        }
    }
    assert!(drawn > 100, "{drawn} pictures");
}
