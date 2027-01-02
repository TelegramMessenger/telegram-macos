use std::ops::Range;
use telegram_media_mix::Transform;
use telegram_media_mix::film::{Cut, Edit, Film, Picture, SECOND, Shot, Sound, Source, ticks};

const FRAME: i64 = SECOND / 600;
const UPRIGHT: [f64; 6] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];

fn transform([a, b, c, d, x, y]: [f64; 6]) -> Transform {
    Transform { matrix: [a, b, c, d], translation: [x, y] }
}

fn picture(span: Range<i64>, size: [f64; 2], rate: f64) -> Picture {
    Picture { span, transform: transform(UPRIGHT), shot: Shot { size, rate } }
}

fn movie(length: i64, rate: f64) -> Film {
    Film::of_file(0, Some(picture(0..length, [8.0, 4.0], rate)), Vec::new())
}

fn sound(span: Range<i64>) -> Sound {
    Sound { span, rate: 48000, channels: 1 }
}

fn cut(film: &Film, source: Source, cut: Cut, at: i64, track: Option<i32>) -> Edit<'_> {
    Edit { film, source, cut, at, track, keeps_transform: false }
}

fn parts(film: &Film) -> Vec<(usize, Range<i64>, i64)> {
    let track = film.pictures.first().unwrap();
    track.segments.iter().map(|part| (part.file, part.span.clone(), part.source)).collect()
}

struct Random(u64);

impl Random {
    fn below(&mut self, count: i64) -> i64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as i64 % count
    }
}

#[test]
fn times_of_a_decoder_become_ticks() {
    assert_eq!(ticks(1001, 30000), Some(23_543_520));
    assert_eq!(ticks(1, 1_000_000), Some(706));
    assert_eq!(ticks(7 * 1_000_000 + 1, 1_000_000), Some(7 * SECOND + 706));
    assert_eq!(ticks(i64::MAX, 1), Some(100_000_000 * SECOND));
    assert_eq!(ticks(i64::MAX, i32::MAX), Some(100_000_000 * SECOND));
    assert_eq!([ticks(-1, 1), ticks(1, 0), ticks(1, -5)], [None; 3]);
}

#[test]
fn random_edits_match_a_simple_model() {
    let mut random = Random(7);
    let (frames, steps) = ([6, 6, 9], [60, 30, 60]);
    let films: Vec<_> = frames.iter().zip(steps).map(|(count, step)| movie(count * step * FRAME, 10.0)).collect();
    for _ in 0..60 {
        let (mut film, mut track) = (Film::default(), None);
        let mut model: Vec<Option<(usize, i64)>> = Vec::new();
        let mut files = Vec::new();
        for _ in 0..=random.below(4) {
            let source = random.below(3) as usize;
            let length = frames[source] * steps[source];
            let start = random.below(length / 3 - 7) * 3;
            let count = (length - start).min(12 + random.below(66) * 3);
            let place = random.below(model.len() as i64 / 3 + 20) * 3;
            let range = start * FRAME..(start + count) * FRAME;
            let edit = cut(&films[source], Source::Picture, Cut::Track(range.clone()), place * FRAME, track);
            let (id, clip) = film.insert(&edit).unwrap();
            assert_eq!((id, clip), (1, range));
            (track, files) = (Some(id), [files, vec![source]].concat());
            if random.below(2) == 0 {
                files = film.keep_used_files().unwrap().iter().map(|file| files[*file]).collect();
            }
            let place = place as usize;
            model.resize(model.len().max(place), None);
            model.splice(place..place, (start..start + count).map(|frame| Some((source, frame / steps[source]))));
        }
        assert_eq!(film.length, model.len() as i64 * FRAME);
        let segments = &film.pictures[0].segments;
        for (index, expected) in model.iter().enumerate() {
            let time = index as i64 * FRAME;
            let shown = segments.iter().find(|segment| segment.span.contains(&time)).map(|segment| {
                let source = files[segment.file];
                (source, (segment.source + time - segment.span.start) / FRAME / steps[source])
            });
            assert_eq!(shown, *expected);
        }
    }
}

#[test]
fn a_clip_inside_a_track_moves_the_rest() {
    let (first, second) = (movie(6 * SECOND / 10, 10.0), movie(6 * SECOND / 20, 20.0));
    let mut film = Film::default();
    film.insert(&cut(&first, Source::Picture, Cut::Whole, 0, None)).unwrap();
    let clip = Cut::Track(0..SECOND / 10);
    assert_eq!(film.insert(&cut(&second, Source::Picture, clip, SECOND / 4, Some(1))), Some((1, 0..SECOND / 10)));
    let [quarter, end, whole] = [150, 210, 420].map(|frame| frame * FRAME);
    assert_eq!(parts(&film), [(0, 0..quarter, 0), (1, quarter..end, 0), (0, end..whole, quarter)]);
    assert!((film.pictures[0].rate() - 80.0 / 7.0).abs() < 1e-9);
    assert_eq!(film.length, whole);
}

#[test]
fn an_edited_film_is_a_source_with_its_gaps_and_files() {
    let (first, second) = (movie(SECOND, 10.0), movie(SECOND, 20.0));
    let mut inner = Film::default();
    inner.insert(&cut(&first, Source::Picture, Cut::Whole, 0, None)).unwrap();
    inner.insert(&cut(&second, Source::Picture, Cut::Whole, 2 * SECOND, Some(1))).unwrap();
    let mut film = Film::default();
    film.insert(&cut(&first, Source::Picture, Cut::Whole, 0, None)).unwrap();
    let clip = Cut::Track(SECOND / 2..5 * SECOND / 2);
    film.insert(&cut(&inner, Source::Picture, clip, SECOND, Some(1))).unwrap();
    let half = SECOND / 2;
    assert_eq!(parts(&film), [(0, 0..2 * half, 0), (1, 2 * half..3 * half, half), (2, 5 * half..6 * half, 0)]);
}

#[test]
fn a_piece_of_a_film_keeps_only_its_files() {
    let sounds = || vec![sound(0..SECOND)];
    let files = [0, 1, 2].map(|_| Film::of_file(0, Some(picture(0..SECOND, [8.0, 4.0], 10.0)), sounds()));
    let mut film = Film::default();
    for (index, file) in (0..).zip(&files) {
        film.insert(&cut(file, Source::Picture, Cut::Whole, index * SECOND, Some(1))).unwrap();
        film.insert(&cut(file, Source::Sound(0), Cut::Whole, index * SECOND, Some(2))).unwrap();
    }
    assert_eq!(film.files, 6);
    let mut piece = Film::default();
    let last = Cut::Track(5 * SECOND / 2..3 * SECOND);
    piece.insert(&cut(&film, Source::Sound(0), last.clone(), 0, None)).unwrap();
    piece.insert(&cut(&film, Source::Picture, last, 0, None)).unwrap();
    assert_eq!((piece.keep_used_files(), piece.files), (Some(vec![10, 5]), 2));
    assert_eq!((piece.pictures[0].segments[0].file, piece.sounds[0].segments[0].file), (0, 1));
    assert_eq!(piece.keep_used_files(), Some(vec![0, 1]));
    for _ in 0..40 {
        let mut twice = Film::default();
        for at in [0, SECOND / 4] {
            twice.insert(&cut(&piece, Source::Picture, Cut::Track(0..SECOND / 4), at, Some(1))).unwrap();
        }
        assert_eq!(twice.keep_used_files().unwrap().len(), 2);
        piece = twice;
    }
    piece.files = 1;
    assert_eq!(piece.keep_used_files(), None);
}

#[test]
fn joined_clips_stick_to_the_last_cut() {
    let length = ticks(47 * 1001, 30000).unwrap();
    let film = movie(length, 29.97);
    let mut joined = Film::default();
    let mut at = 0;
    for _ in 0..3 {
        joined.insert(&cut(&film, Source::Picture, Cut::Whole, at, Some(1))).unwrap();
        at = joined.length / FRAME * FRAME;
    }
    assert_eq!(joined.length, 3 * length);
    assert!(parts(&joined).windows(2).all(|pair| pair[0].1.end == pair[1].1.start));
    for (shift, start) in [(FRAME, length), (FRAME + 1, length + FRAME + 1), (-FRAME, length)] {
        let mut film = Film::default();
        film.insert(&cut(&movie(length, 30.0), Source::Picture, Cut::Whole, 0, None)).unwrap();
        film.insert(&cut(&movie(length, 30.0), Source::Picture, Cut::Whole, length + shift, Some(1))).unwrap();
        assert_eq!(parts(&film).last().unwrap().1.start, start);
    }
    let mut early = Film::default();
    early.insert(&cut(&film, Source::Picture, Cut::Whole, -5 * SECOND, None)).unwrap();
    assert_eq!(parts(&early), [(0, 0..length, 0)]);
}

#[test]
fn a_trim_keeps_the_gaps_of_the_film_and_a_clip_closes_them() {
    let file =
        Film::of_file(4 * SECOND, Some(picture(SECOND..2 * SECOND, [8.0, 4.0], 10.0)), vec![sound(0..3 * SECOND)]);
    let wanted = SECOND / 2..9 * SECOND;
    let mut trim = Film::default();
    let clip = trim.insert(&cut(&file, Source::Picture, Cut::Film(wanted.clone()), 0, None)).unwrap();
    assert_eq!(clip, (1, SECOND / 2..4 * SECOND));
    assert_eq!(trim.insert(&cut(&file, Source::Sound(0), Cut::Film(wanted.clone()), 0, None)).unwrap().0, 2);
    assert_eq!(parts(&trim), [(0, SECOND / 2..3 * SECOND / 2, SECOND)]);
    assert_eq!((trim.length, trim.sound_end()), (7 * SECOND / 2, 5 * SECOND / 2));
    let mut film = Film::default();
    assert_eq!(film.insert(&cut(&file, Source::Picture, Cut::Track(wanted), 0, None)).unwrap().1, SECOND..2 * SECOND);
    assert_eq!(parts(&film), [(0, 0..SECOND, SECOND)]);
    let past = Cut::Film(2 * SECOND..3 * SECOND);
    assert_eq!(film.insert(&cut(&file, Source::Picture, past, 0, None)), None);
    assert_eq!(film.length, SECOND);
}

#[test]
fn a_sound_that_starts_later_stays_in_its_place() {
    let file = Film::of_file(0, None, vec![sound(SECOND..3 * SECOND), sound(0..SECOND)]);
    let mut film = Film::default();
    for (source, start) in [(0, 2 * SECOND), (1, SECOND)] {
        let range = Cut::Track(0..2 * SECOND);
        let (id, _) = film.insert(&cut(&file, Source::Sound(source), range, SECOND, None)).unwrap();
        let track = film.sounds.iter().find(|track| track.id == id).unwrap();
        assert_eq!((track.segments[0].span.start, track.segments[0].part.stream), (start, source));
    }
    assert_eq!(film.insert(&cut(&file, Source::Sound(2), Cut::Whole, 0, None)), None);
    assert_eq!(film.insert(&cut(&file, Source::Picture, Cut::Whole, 0, None)), None);
    assert_eq!(film.insert(&cut(&file, Source::Sound(0), Cut::Track(-SECOND..SECOND), 0, None)), None);
}

#[test]
fn tracks_get_the_wanted_number_when_it_is_free() {
    let file = Film::of_file(0, Some(picture(0..SECOND, [8.0, 4.0], 10.0)), vec![sound(0..SECOND)]);
    let mut film = Film::default();
    let mut add = |source, track| film.insert(&cut(&file, source, Cut::Whole, 0, track)).map(|(id, _)| id);
    let wanted =
        [(None, 1), (Some(5), 5), (None, 6), (Some(5), 5), (Some(0), 7), (Some(-3), 8), (Some(2), 2), (None, 9)];
    for (track, id) in wanted {
        assert_eq!(add(Source::Picture, track), Some(id));
    }
    assert_eq!(add(Source::Sound(0), Some(5)), Some(10));
    assert_eq!(add(Source::Sound(0), Some(10)), Some(10));
    assert_eq!(add(Source::Picture, Some(i32::MAX)), Some(i32::MAX));
    assert_eq!(add(Source::Picture, None), None);
    assert_eq!(film.pictures.len() + film.sounds.len(), 9);
}

#[test]
fn endless_movies_stay_in_bounds() {
    let endless = ticks(i64::MAX, 1).unwrap();
    let file = Film::of_file(endless, Some(picture(endless..2 * endless, [8.0, 4.0], 30.0)), Vec::new());
    let mut film = Film::default();
    for _ in 0..200 {
        assert!(film.insert(&cut(&file, Source::Picture, Cut::Whole, endless, Some(1))).is_some());
    }
    assert!(film.length / SECOND > 1_000_000_000);
}

#[test]
fn strange_frame_rates_fall_back_to_the_usual_step() {
    let usual = [1e-20, -1.0, 0.0, f64::NAN, f64::INFINITY, 1e30].map(|rate| (rate, 3000));
    for (rate, step) in usual.into_iter().chain([(0.5, 180_000), (25.0, 3600), (29.97, 3003), (90_000.0, 1)]) {
        assert_eq!(movie(SECOND, rate).pictures[0].step(), step, "{rate}");
    }
    assert_eq!(movie(0, 30.0).pictures[0].rate(), 0.0);
}

#[test]
fn turned_pictures_land_where_they_are_shown() {
    type Place = fn(f64, f64) -> (f64, f64);
    let turns: [([f64; 6], Place); 5] = [
        (UPRIGHT, |x, y| (x, y)),
        ([0.0, 1.0, -1.0, 0.0, 4.0, 0.0], |x, y| (3.0 - y, x)),
        ([-1.0, 0.0, 0.0, -1.0, 8.0, 4.0], |x, y| (7.0 - x, 3.0 - y)),
        ([0.0, -1.0, 1.0, 0.0, 0.0, 8.0], |x, y| (y, 7.0 - x)),
        ([-1.0, 0.0, 0.0, 1.0, 8.0, 0.0], |x, y| (7.0 - x, y)),
    ];
    for (turn, place) in turns {
        let file = Film::of_file(
            0,
            Some(Picture { transform: transform(turn), ..picture(0..SECOND, [8.0, 4.0], 10.0) }),
            vec![],
        );
        let track = &file.pictures[0];
        let [width, height] = track.oriented_size();
        assert_eq!([width, height], if turn[0] == 0.0 { [4.0, 8.0] } else { [8.0, 4.0] });
        let Transform { matrix: [a, b, c, d], translation: [left, top] } = track.orientation(track.size());
        for (x, y) in [(0.0, 0.0), (7.0, 0.0), (2.0, 3.0), (5.0, 1.0)] {
            let (from, up) = (x + 0.5, 4.0 - y - 0.5);
            let (column, row) = place(x, y);
            assert_eq!([a * from + c * up + left, height - (b * from + d * up + top)], [column + 0.5, row + 0.5]);
        }
    }
}

#[test]
fn a_clip_of_another_size_fills_only_an_upright_track() {
    let quarter = [0.0, 1.0, -1.0, 0.0, 8.0, 0.0];
    let (wide, small) = ([16.0, 8.0], [8.0, 4.0]);
    for (turn, whole, drawn, shown) in [(UPRIGHT, wide, wide, wide), (quarter, [8.0, 16.0], small, [4.0, 8.0])] {
        let large = Picture { transform: transform(turn), ..picture(0..SECOND, wide, 10.0) };
        let large = Film::of_file(0, Some(large), Vec::new());
        let mut film = Film::default();
        film.insert(&Edit { keeps_transform: true, ..cut(&large, Source::Picture, Cut::Whole, 0, None) }).unwrap();
        film.insert(&cut(&movie(SECOND, 10.0), Source::Picture, Cut::Whole, SECOND, Some(1))).unwrap();
        let track = &film.pictures[0];
        let Transform { matrix: [a, b, c, d], translation: [left, top] } =
            track.orientation(track.segments[1].part.size);
        let corners = [(0.0, 0.0), (drawn[0], 0.0), (0.0, drawn[1]), (drawn[0], drawn[1])]
            .map(|(x, y): (f64, f64)| [a * x + c * y + left, b * x + d * y + top]);
        assert_eq!(track.oriented_size(), whole);
        for side in 0..2 {
            let edges = corners.map(|corner| corner[side]);
            assert_eq!(edges.iter().copied().fold(f64::INFINITY, f64::min), 0.0);
            assert_eq!(edges.iter().copied().fold(0.0, f64::max), shown[side]);
        }
    }
}

#[test]
fn a_film_is_as_long_as_its_longest_part() {
    let film = |duration, sound_end| {
        Film::of_file(duration, Some(picture(0..SECOND, [8.0, 4.0], 30.0)), vec![sound(0..sound_end)])
    };
    assert_eq!(
        [film(0, 1).length, film(3 * SECOND, 1).length, film(1, 2 * SECOND).length],
        [1, 3, 2].map(|length| length * SECOND)
    );
    let silent = Film::of_file(0, None, vec![sound(0..SECOND), sound(0..SECOND)]);
    assert_eq!(silent.sounds.iter().map(|track| track.id).collect::<Vec<_>>(), [1, 2]);
    assert_eq!(film(0, 1).sounds[0].id, 2);
    let mut longer = film(0, 1);
    assert_eq!(longer.insert(&cut(&silent, Source::Sound(0), Cut::Whole, 0, None)).unwrap().0, 3);
    let mut edited = Film::default();
    edited.insert(&cut(&film(0, 1), Source::Picture, Cut::Whole, FRAME, None)).unwrap();
    assert_eq!(edited.pictures[0].segments[0].span, 0..SECOND);
}

#[test]
fn a_kept_frame_lasts_until_the_film_ends() {
    let file = movie(SECOND, 10.0);
    let mut film = Film::default();
    film.insert(&cut(&file, Source::Picture, Cut::Whole, 0, None)).unwrap();
    let tenth = SECOND / 10;
    assert_eq!(film.spans(&[4 * tenth, 5 * tenth]), [0..4 * tenth, 4 * tenth..SECOND]);
    assert_eq!(
        film.spans(&[4 * tenth, 3 * tenth, 20 * tenth]),
        [0..4 * tenth, 4 * tenth..4 * tenth, 4 * tenth..2 * SECOND]
    );
    assert_eq!(film.spans(&[SECOND - FRAME, 0]), [0..SECOND, SECOND..SECOND]);
    assert_eq!(film.spans(&[]), []);
}
