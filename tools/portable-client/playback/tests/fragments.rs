use client_playback::answer;
use std::collections::HashMap;

const BLOCK: usize = 256 << 10;
const TONE: &[u8] = include_bytes!("media/tone.mp4");
const KEYS: [std::ops::Range<usize>; 2] = [48..2504, 15757..18079];

fn request(command: u64, id: u64, fields: &[&[u8]]) -> Vec<u8> {
    [&command.to_le_bytes()[..], &id.to_le_bytes()].into_iter().chain(fields.iter().copied()).flatten().copied().collect()
}

fn word(bytes: &[u8], index: usize) -> u64 {
    u64::from_le_bytes(bytes[index * 8..index * 8 + 8].try_into().unwrap())
}

fn bx(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(8 + body.len() as u32).to_be_bytes()[..], name, body].concat()
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|value| value.to_be_bytes()).collect()
}

fn fragment(index: u32, padding: usize) -> Vec<u8> {
    let key = &TONE[KEYS[index as usize % 2].clone()];
    let head = |offset| {
        let track = [bx(b"tfhd", &words(&[0x20038, 1, 15360, key.len() as u32, 0])), bx(b"tfdt", &words(&[0, 61440 + index * 15360])), bx(b"trun", &words(&[1, 1, offset]))].concat();
        bx(b"moof", &[bx(b"mfhd", &words(&[0, index + 1])), bx(b"traf", &track)].concat())
    };
    let size = head(0).len() as u32 + 8;
    [head(size), bx(b"mdat", &[key, &vec![0; padding]].concat())].concat()
}

fn film(fragments: u32, padding: usize) -> Vec<u8> {
    let mut file = TONE.to_vec();
    let list = file.windows(4).position(|name| name == b"elst").unwrap() + 12;
    file[list..list + 4].fill(0);
    file.extend((0..fragments).flat_map(|index| fragment(index, padding)));
    file
}

struct Client<'a> {
    file: &'a [u8],
    id: u64,
    rounds: usize,
    asked: HashMap<usize, usize>,
}

impl<'a> Client<'a> {
    fn new(file: &'a [u8], id: u64) -> Self {
        Self { file, id, rounds: 0, asked: HashMap::new() }
    }

    fn ask(&mut self, first: Vec<u8>, again: &[u8]) -> Option<Vec<u8>> {
        let mut reply = answer(&first)?;
        while word(&reply, 0) == 1 {
            let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
            for block in offset / BLOCK..(offset + length).div_ceil(BLOCK) {
                *self.asked.entry(block).or_default() += 1;
            }
            self.rounds += 1;
            assert!(self.rounds < 1_000, "the file is asked for without end");
            answer(&request(2, self.id, &[&(offset as u64).to_le_bytes(), &self.file[offset..offset + length]]))?;
            reply = answer(again)?;
        }
        Some(reply[8..].to_vec())
    }

    fn open(&mut self) -> Option<Vec<u8>> {
        let first = request(1, self.id, &[&(self.file.len() as u64).to_le_bytes(), &160u32.to_le_bytes(), &30u32.to_le_bytes()]);
        self.ask(first, &request(3, self.id, &[]))
    }

    fn frame(&mut self, from: u64) -> (u64, Vec<u8>) {
        let body = request(4, self.id, &[&from.to_le_bytes(), &1u32.to_le_bytes()]);
        let reply = self.ask(body.clone(), &body).unwrap();
        assert_eq!(word(&reply, 1), 1);
        (word(&reply, 2), reply[24..].to_vec())
    }
}

#[test]
fn opens_a_film_whose_fragments_do_not_fit_into_the_store_and_jumps_in_it() {
    let file = film(450, BLOCK);
    let mut client = Client::new(&file, 1);
    let info = client.open().unwrap();
    assert_eq!((word(&info, 0), word(&info, 1)), (160, 90));
    assert!(client.asked.values().all(|&times| times == 1));
    assert!(client.rounds <= 400 + file.len() / BLOCK, "{}", client.rounds);
    let pictures = [0, 1].map(|second| client.frame(second * 1_000_000).1);
    assert!(pictures[0] != pictures[1]);
    for second in [453, 200, 5, 452] {
        client.rounds = 0;
        let (start, found) = client.frame(second * 1_000_000);
        assert!((second * 1_000_000 - 70_000..=second * 1_000_000).contains(&start), "{start}");
        assert!(found == pictures[second as usize % 2], "{second}");
        assert!(client.rounds <= 2, "{}", client.rounds);
    }
}

#[test]
fn shows_the_same_frames_as_a_film_that_fits_into_the_store() {
    let [near, far] = [(2, 0), (3, BLOCK)].map(|(id, padding)| {
        let file = film(450, padding);
        let mut client = Client::new(&file, id);
        let info = client.open().unwrap();
        let mut frames = vec![client.frame(0)];
        for _ in 1..570 {
            frames.push(client.frame(frames[frames.len() - 1].0 + 1));
        }
        (info, frames)
    });
    assert_eq!(near.1[568].0, 452_000_000);
    assert!(near == far);
}

#[test]
fn refuses_a_film_with_too_many_headers() {
    let mut file = film(1, 0);
    file.extend(bx(b"free", &[0; 1]).repeat((64 << 20) / 8));
    let mut client = Client::new(&file, 4);
    assert!(client.open().is_none());
    assert!(client.rounds > 32);
}
