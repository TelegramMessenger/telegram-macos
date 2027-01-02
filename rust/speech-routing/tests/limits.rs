use telegram_caption_wire::{Event as Recognized, Word};
use telegram_speech_routing::{Caption, Captions, Event, Order, Route, Routing, SILENCE, Verdict};

const SECOND: usize = 16_000;

struct Call {
    captions: Captions,
    now: f64,
}

fn route(key: &str, language: &str) -> Route {
    Route { key: key.into(), candidates: Vec::new(), languages: vec![language.into()], variants: Vec::new() }
}

fn said(text: &str) -> Recognized<'_> {
    Recognized::Commit(vec![Word { text: text.into(), start: 0.0, end: 0.0, join: false }])
}

fn end(probability: f32) -> Recognized<'static> {
    Recognized::EndOfTurn { at: 0.0, probability }
}

fn opened(orders: &[Order]) -> Vec<u64> {
    let opened =
        orders.iter().filter_map(|order| if let Order::Open { stream, .. } = order { Some(*stream) } else { None });
    opened.collect()
}

fn decoded(orders: &[Order]) -> Vec<usize> {
    let sounds =
        orders.iter().filter_map(|order| if let Order::Decode { sound, .. } = order { Some(sound) } else { None });
    sounds.map(|sound| sound.ranges().iter().map(|range| range.end - range.start).sum()).collect()
}

fn asked(orders: &[Order]) -> Option<(u64, usize, f64)> {
    orders.iter().find_map(|order| match order {
        Order::Identify { request, sound, seconds, .. } => {
            Some((*request, sound.ranges().iter().map(|range| range.end - range.start).sum(), *seconds))
        }
        _ => None,
    })
}

fn shown(orders: &[Order]) -> Option<&[Caption]> {
    orders.iter().find_map(|order| if let Order::Show(captions) = order { Some(&captions[..]) } else { None })
}

fn finishes(orders: &[Order]) -> bool {
    orders.iter().any(|order| matches!(order, Order::Finish { .. }))
}

impl Call {
    fn new(detects_language: bool) -> Self {
        let mut call = Self { captions: Captions::new(detects_language, None, 4), now: 0.0 };
        assert_eq!(call.step(Event::Started(route("a", "en"))), []);
        call
    }

    fn step(&mut self, event: Event) -> Vec<Order> {
        self.captions.step(event, self.now)
    }

    fn hear(&mut self, speaker: u32, count: usize) -> Vec<Order> {
        self.step(Event::Heard { speaker, count, is_speaking: true })
    }

    fn quiet(&mut self, speaker: u32, count: usize) -> Vec<Order> {
        self.step(Event::Heard { speaker, count, is_speaking: false })
    }

    fn tick(&mut self, seconds: f64) -> Vec<Order> {
        self.now += seconds;
        self.step(Event::Tick)
    }

    fn open(&mut self, speaker: u32, count: usize) -> u64 {
        let stream = opened(&self.hear(speaker, count))[0];
        self.step(Event::Ready { stream });
        stream
    }

    fn decode(&mut self, stream: u64, events: Vec<Recognized>) -> Vec<Order> {
        self.step(Event::Decoded { stream, events })
    }

    fn drain(&mut self, stream: u64) -> Vec<usize> {
        let (mut all, mut orders) = (Vec::new(), self.step(Event::Ready { stream }));
        while let [count] = decoded(&orders)[..] {
            all.push(count);
            orders = self.decode(stream, Vec::new());
        }
        all
    }
}

#[test]
fn half_a_second_before_the_speech_is_kept_and_sound_goes_in_parts_of_5120() {
    for (before, kept) in [(7_999, 7_999), (8_000, 8_000), (8_001, 8_000)] {
        let mut call = Call::new(false);
        assert_eq!(call.quiet(1, before), []);
        let stream = opened(&call.hear(1, 1))[0];
        let parts = call.drain(stream);
        assert_eq!((parts[0], parts.iter().sum::<usize>()), (5_120, kept + 1));
        assert_eq!(call.hear(1, 0), []);
    }
}

#[test]
fn a_minute_of_a_sentence_is_kept_and_then_it_is_finished() {
    let mut call = Call::new(false);
    let stream = opened(&call.hear(1, 60 * SECOND + 1))[0];
    assert_eq!(call.drain(stream).iter().sum::<usize>(), 60 * SECOND);

    for (count, is_over) in [(60 * SECOND - 2, false), (60 * SECOND - 1, true)] {
        let mut call = Call::new(false);
        let stream = opened(&call.hear(1, count))[0];
        call.drain(stream);
        assert_eq!(decoded(&call.hear(1, 1)), [1]);
        assert_eq!(finishes(&call.decode(stream, Vec::new())), is_over);
    }
}

#[test]
fn a_stream_waits_with_62_seconds_of_sound_at_most() {
    let mut call = Call::new(false);
    assert_eq!(opened(&call.hear(1, 1)).len(), 1);
    for _ in 0..61 {
        assert_eq!(call.hear(1, SECOND), []);
    }
    assert_eq!(call.hear(1, SECOND - 1), []);
    assert_eq!(call.hear(1, 1), [Order::Fail]);
}

#[test]
fn two_seconds_of_a_speaker_who_comes_back_are_kept() {
    for (count, kept) in [(2 * SECOND, 2 * SECOND), (2 * SECOND + 1, 2 * SECOND)] {
        let mut call = Call::new(false);
        let stream = call.open(1, 5_120);
        call.decode(stream, Vec::new());
        assert!(finishes(&call.tick(6.1)));
        assert_eq!(call.hear(1, count), []);
        let next = opened(&call.step(Event::Finished { stream, events: Vec::new() }))[0];
        assert_eq!(call.drain(next).iter().sum::<usize>(), kept);
    }
}

#[test]
fn the_language_is_asked_after_half_a_second_and_then_after_more_speech() {
    let mut call = Call::new(true);
    assert_eq!(asked(&call.hear(1, 7_999)), None);
    let (request, count, seconds) = asked(&call.hear(1, 1)).unwrap();
    assert_eq!((count, seconds), (8_000, 1.0));
    call.step(Event::Identified { request, verdict: None, language: None, routing: None });
    assert_eq!(asked(&call.hear(1, 7_999)), None);
    let routing = Routing::new(vec![("a".into(), vec!["en".into()])], vec!["a".into()], Vec::new()).unwrap();
    for (speech_seconds, next) in [(1.0, 2.0), (1.9, 2.4), (2.0, 5.0), (5.0, 10.0), (10.0, 20.0), (19.9, 20.4)] {
        let (request, _, _) = asked(&call.hear(1, 8_000)).unwrap();
        let verdict = Some(Verdict { probabilities: &[("en", 0.95)], speech_seconds });
        call.step(Event::Identified { request, verdict, language: None, routing: Some(&routing) });
        let (request, _, seconds) = asked(&call.hear(1, 8_000)).unwrap();
        assert!((seconds - next).abs() < 1e-9, "{speech_seconds}: {seconds}");
        call.step(Event::Identified { request, verdict: None, language: None, routing: None });
    }
    let (request, _, _) = asked(&call.hear(1, 8_000)).unwrap();
    let verdict = Some(Verdict { probabilities: &[("en", 0.95)], speech_seconds: 20.0 });
    call.step(Event::Identified { request, verdict, language: None, routing: Some(&routing) });
    assert_eq!(asked(&call.hear(1, SECOND)), None);
}

#[test]
fn a_language_that_stays_unknown_is_asked_about_for_30_seconds_of_speech_and_a_minute_of_sound() {
    for (speech_seconds, goes_on) in [(29.5, true), (29.6, false)] {
        let mut call = Call::new(true);
        let (request, _, _) = asked(&call.hear(1, 8_000)).unwrap();
        let verdict = Some(Verdict { probabilities: &[], speech_seconds });
        call.step(Event::Identified { request, verdict, language: None, routing: None });
        assert_eq!(asked(&call.hear(1, 8_000)).is_some(), goes_on);
    }
    let mut call = Call::new(true);
    let (request, count, _) = asked(&call.hear(1, 60 * SECOND + 1)).unwrap();
    assert_eq!(count, 60 * SECOND);
    call.step(Event::Identified { request, verdict: None, language: None, routing: None });
    assert_eq!(asked(&call.hear(1, SECOND)), None);
}

#[test]
fn thirty_two_people_are_followed_and_four_of_them_get_captions() {
    let mut call = Call::new(false);
    let streams: Vec<_> = (0..5).map(|speaker| opened(&call.hear(speaker, 960)).len()).collect();
    assert_eq!(streams, [1, 1, 1, 1, 0]);
    for speaker in 5..32 {
        assert_eq!(call.quiet(speaker, 960), []);
    }
    assert_eq!(call.quiet(32, 960), [Order::Forget { speaker: 32, until: None }]);
}

#[test]
fn five_models_are_loaded_at_most() {
    let languages = ["de", "fr", "es", "it", "no", "ru"];
    let groups = languages.iter().map(|language| (format!("m-{language}"), vec![(*language).to_owned()]));
    let routing = Routing::new(groups.collect(), Vec::new(), Vec::new()).unwrap();
    let mut call = Call::new(true);
    let mut models = Vec::new();
    for (speaker, language) in (0..).zip(languages) {
        call.hear(speaker, 960);
        let orders = call.step(Event::Recalled { speaker, language: Some(language), routing: Some(&routing) });
        models.extend(orders.into_iter().filter(|order| matches!(order, Order::Load { .. })));
    }
    assert_eq!((languages.len(), models.len()), (6, 5));
}

#[test]
fn a_model_has_60_seconds_to_load_and_a_stream_6_to_decode() {
    let routing = Routing::new(vec![("b".into(), vec!["de".into()])], Vec::new(), Vec::new()).unwrap();
    for (seconds, is_dropped) in [(59.9, false), (60.0, true)] {
        let mut call = Call::new(true);
        let stream = opened(&call.hear(1, 960))[0];
        let orders = call.step(Event::Recalled { speaker: 1, language: Some("de"), routing: Some(&routing) });
        let [Order::Load { model, .. }] = orders[..] else { panic!("{orders:?}") };
        for _ in 0..11 {
            call.now += 5.0;
            call.hear(1, 1);
        }
        call.now += seconds - 55.0;
        call.hear(1, 1);
        assert_eq!(call.step(Event::Tick).contains(&Order::Unload { model }), is_dropped);
        assert_ne!(stream, model);
    }
    for (seconds, has_failed) in [(5.9, false), (6.0, true)] {
        let mut call = Call::new(false);
        call.open(1, 960);
        call.now += seconds;
        call.hear(1, 1);
        assert_eq!(call.step(Event::Tick).contains(&Order::Fail), has_failed);
    }
}

#[test]
fn silence_follows_after_120_ms_and_then_every_60() {
    let mut call = Call::new(false);
    call.open(1, 960);
    let silence = [Order::Silence { speaker: 1 }];
    assert_eq!(call.tick(0.119), []);
    assert_eq!(call.tick(0.002), silence);
    assert_eq!(call.tick(0.059), []);
    assert_eq!(call.tick(0.002), silence);
    assert_eq!(SILENCE, 960);
}

#[test]
fn a_sentence_is_finished_after_a_pause_a_sure_end_or_180_characters() {
    for (pause, is_over) in [(1.59, false), (1.6, true)] {
        let mut call = Call::new(false);
        let stream = call.open(1, 960);
        call.decode(stream, vec![said("one"), end(0.5)]);
        call.now += pause;
        assert_eq!(finishes(&call.quiet(1, 960)) || finishes(&call.decode(stream, Vec::new())), is_over);
    }
    let sentences = [(vec![said("one"), end(0.5)], false), (vec![said("one"), end(0.51)], true)];
    let (short, long, joined) = ("é".repeat(179), "é".repeat(180), "👩‍👧".repeat(179));
    let texts = [(short, false), (long, true), (joined, false)];
    let texts = texts.iter().map(|(text, is_over)| (vec![said(text)], *is_over));
    for (events, is_over) in sentences.into_iter().chain(texts) {
        let mut call = Call::new(false);
        let stream = opened(&call.hear(1, 960))[0];
        call.step(Event::Ready { stream });
        call.decode(stream, Vec::new());
        call.hear(1, 960);
        assert_eq!(finishes(&call.decode(stream, events)), is_over);
    }
}

#[test]
fn a_finish_has_two_seconds_and_a_caption_stays_for_six() {
    for (seconds, is_over) in [(5.99, false), (6.0, true)] {
        let mut call = Call::new(false);
        let stream = call.open(1, 960);
        let orders = call.decode(stream, vec![said("one")]);
        assert_eq!(shown(&orders).unwrap()[0].text, "one");
        let orders = call.tick(seconds);
        assert_eq!((finishes(&orders), shown(&orders)), (is_over, None));
        assert_eq!(shown(&call.tick(0.02)), Some(&[][..]));
    }
    for (seconds, is_over) in [(1.99, false), (2.0, true)] {
        let mut call = Call::new(false);
        let stream = call.open(1, 960);
        call.decode(stream, vec![said("one")]);
        call.tick(6.0);
        let orders = call.tick(seconds);
        assert_eq!(orders.contains(&Order::Close { stream }), is_over);
        assert_eq!(shown(&orders), Some(&[][..]));
    }
}

#[test]
fn nothing_follows_the_failure_of_a_call() {
    let mut call = Call::new(false);
    let stream = call.open(1, 960);
    assert!(call.step(Event::Failed { stream }).contains(&Order::Fail));
    assert_eq!(call.decode(stream, vec![said("late")]), []);
    assert_eq!(call.hear(2, 960), []);
    assert_eq!(call.tick(1.0), []);
}
