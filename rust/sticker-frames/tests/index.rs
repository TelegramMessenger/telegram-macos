use telegram_sticker_frames::{Entry, Index};

const FRAME_SIZE: usize = 5000;

fn index(frames: impl IntoIterator<Item = (i64, Entry)>) -> Index {
    Index { fps: 60, start_frame: -1, end_frame: i32::MAX, frames: frames.into_iter().collect() }
}

fn text(index: &Index) -> String {
    let mut text = format!("{},{},{}", index.fps, index.start_frame, index.end_frame);
    for (frame, Entry { offset, length, finished }) in &index.frames {
        text += &format!(",{frame}:{offset}:{length}:{finished}");
    }
    text
}

fn recorded() -> String {
    std::env::var("SWIFT_INDEX")
        .map(|path| std::fs::read_to_string(path).expect("answers"))
        .unwrap_or(include_str!("index.txt").into())
}

#[test]
fn files_of_swift_give_the_same_index_and_changed_files_never_another_one() {
    let mut read = [0; 2];
    for line in recorded().lines() {
        let [kind, answer, digits] = line.split(' ').collect::<Vec<_>>()[..] else { panic!("line") };
        let file: Vec<u8> =
            (0..digits.len()).step_by(2).map(|at| u8::from_str_radix(&digits[at..at + 2], 16).unwrap()).collect();
        let index = Index::decode(&file, FRAME_SIZE);
        assert!(index.is_some() || kind == "changed", "{answer}");
        if let Some(index) = index {
            assert_eq!(text(&index), answer);
            read[usize::from(kind == "changed")] += 1;
        }
    }
    assert!(read[0] == 8 && read[1] > 0, "{read:?}");
}

#[test]
fn an_index_survives_a_round_trip_with_numbers_and_tables_of_every_width() {
    let numbers = [0, 255, 256, 65535, 65536, u32::MAX.into(), 1 << 32, i64::MAX - 5000];
    let entry =
        |frame: i64| Entry { offset: numbers[frame as usize % 8], length: 1 + frame % 5000, finished: frame % 3 == 0 };
    for count in [0, 1, 14, 15, 60, 61, 300, 20_000] {
        let index = index((0..count).map(|frame| (frame, entry(frame))));
        assert_eq!(Index::decode(&index.encode(), FRAME_SIZE), Some(index));
    }
    let index = index([i64::MIN, -1, i64::MAX].map(|frame| (frame, entry(1))));
    assert_eq!(Index::decode(&index.encode(), FRAME_SIZE), Some(index));
}

#[test]
fn an_index_with_impossible_places_or_a_cut_file_is_refused() {
    let one = |offset, length| index([(3, Entry { offset, length, finished: true })]).encode();
    assert!(Index::decode(&one(0, 5000), FRAME_SIZE).is_some());
    for (offset, length) in [(-1, 8), (i64::MAX, 8), (i64::MIN, 8), (6, 0), (6, -1), (6, 5001)] {
        assert_eq!(Index::decode(&one(offset, length), FRAME_SIZE), None);
    }
    let file = one(6, 8);
    for size in 0..file.len() {
        assert_eq!(Index::decode(&file[..size], FRAME_SIZE), None);
        assert_eq!(Index::decode(&file[file.len() - size..], FRAME_SIZE), None);
    }
}

#[test]
fn wider_offset_tables_accept_padding_but_never_truncate_an_offset() {
    let index = index([(3, Entry { offset: 6, length: 8, finished: true })]);
    let file = index.encode();
    let (data, trailer) = file.split_last_chunk::<32>().unwrap();
    assert_eq!(trailer[6], 1);
    let table = u64::from_be_bytes(trailer[24..].try_into().unwrap()) as usize;
    for width in [2, 3, 4, 8, 9] {
        let mut bytes = data[..table].to_vec();
        for &offset in &data[table..] {
            bytes.extend_from_slice(&[0; 8][..width - 1]);
            bytes.push(offset);
        }
        let mut trailer = *trailer;
        trailer[6] = width as u8;
        bytes.extend_from_slice(&trailer);
        assert_eq!(Index::decode(&bytes, FRAME_SIZE).as_ref(), Some(&index));
        bytes[table] = 1;
        assert_eq!(Index::decode(&bytes, FRAME_SIZE), None);
    }
}
