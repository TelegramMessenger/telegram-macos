use std::collections::HashMap;
use telegram_caption_wire::{Event as Recognized, Word};
use telegram_speech_routing::{Caption, Captions, Event, Order, Route, Routing, SILENCE, Sound, Verdict};

#[derive(Default)]
struct Call {
    captions: Option<Captions>,
    routing: Option<Routing>,
    memory: HashMap<u32, String>,
    sounds: HashMap<u32, (usize, Vec<f32>)>,
    names: HashMap<(char, u64), String>,
    streams: HashMap<u64, u64>,
    counts: HashMap<String, usize>,
}

fn list(text: &str) -> Vec<String> {
    text.split(',').filter(|part| !part.is_empty()).map(str::to_owned).collect()
}

fn pairs(text: &str) -> Vec<(String, String)> {
    list(text).iter().filter_map(|pair| pair.split_once('=')).map(|(a, b)| (a.to_owned(), b.to_owned())).collect()
}

fn number(text: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(text, 16).expect("the bits of a number"))
}

fn words(text: &str) -> Vec<Word<'_>> {
    let parts = text.split('|').filter(|part| !part.is_empty());
    parts
        .map(|part| {
            let (text, join) = part.strip_prefix('+').map_or((part, false), |text| (text, true));
            Word { text: text.into(), start: 0.0, end: 0.0, join }
        })
        .collect()
}

fn recognized<'a>(parts: &[&'a str]) -> Vec<Recognized<'a>> {
    let parts = parts.iter().filter(|part| !part.is_empty());
    parts
        .map(|part| match part.split(':').collect::<Vec<_>>()[..] {
            ["c", text] => Recognized::Commit(words(text)),
            ["p", open, tail] => Recognized::Partial { open: words(open), tail: words(tail) },
            ["l", code] => Recognized::Language(code.into()),
            ["e", at, probability] => {
                Recognized::EndOfTurn { at: at.parse().unwrap(), probability: probability.parse().unwrap() }
            }
            _ => panic!("{part}"),
        })
        .collect()
}

fn runs(samples: &[f32]) -> String {
    let same = |one: &f32, next: &f32| if *one == 0.0 { *next == 0.0 } else { *next == one + 1.0 };
    let runs = samples.chunk_by(same).map(|run| match run[0] {
        0.0 => format!("~{}", run.len()),
        first => format!("{first}+{}", run.len()),
    });
    runs.collect::<Vec<_>>().join(",")
}

fn shown(captions: &[Caption]) -> String {
    if captions.is_empty() {
        return "-".into();
    }
    let lines = captions.iter().map(|Caption { id, speaker, text, is_final, .. }| {
        format!("{id}:{speaker}:{}:{}", u8::from(*is_final), text.replace(' ', "_"))
    });
    lines.collect::<Vec<_>>().join(" ")
}

impl Call {
    fn name(&mut self, kind: char, id: u64, key: &str) -> String {
        let count = self.counts.entry(format!("{kind}{key}")).or_default();
        *count += 1;
        let name = format!("{key}.{count}");
        self.names.insert((kind, id), name.clone());
        name
    }

    fn id(&self, kind: char, name: &str) -> u64 {
        self.names.iter().find(|((other, _), known)| *other == kind && *known == name).expect("a known name").0.1
    }

    fn samples(&self, speaker: u32, sound: &Sound) -> String {
        let (start, samples) = &self.sounds[&speaker];
        let parts: Vec<&[f32]> =
            sound.ranges().iter().map(|range| &samples[range.start - start..range.end - start]).collect();
        runs(&parts.concat())
    }

    fn step(&mut self, event: Event, now: f64, answers: &mut Vec<String>) {
        for order in self.captions.as_mut().expect("a call").step(event, now) {
            let line = match order {
                Order::Load { model, key } => format!("L {}", self.name('m', model, &key)),
                Order::Unload { model } => {
                    assert!(self.streams.values().all(|&used| used != model), "a model that is still in use");
                    format!("U {}", self.names[&('m', model)])
                }
                Order::Open { stream, model, languages } => {
                    self.streams.insert(stream, model);
                    let model = self.names.get(&('m', model)).cloned().unwrap_or("start".into());
                    format!("O {} {model} {}", self.name('s', stream, "s"), languages.join(","))
                }
                Order::Decode { stream, speaker, sound } => {
                    format!("D {} {}", self.names[&('s', stream)], self.samples(speaker, &sound))
                }
                Order::Finish { stream } => format!("F {}", self.names[&('s', stream)]),
                Order::Close { stream } => {
                    self.streams.remove(&stream);
                    format!("C {}", self.names[&('s', stream)])
                }
                Order::Recall { speaker } => {
                    let (language, routing) = (self.memory.get(&speaker).cloned(), self.routing.take());
                    let (language, known) = (language.as_deref(), routing.as_ref());
                    self.step(Event::Recalled { speaker, language, routing: known }, now, answers);
                    self.routing = routing;
                    continue;
                }
                Order::Remember { speaker, language } => {
                    self.memory.insert(speaker, language.clone());
                    format!("R {speaker} {language}")
                }
                Order::Identify { request, speaker, sound, seconds } => {
                    let name = self.name('i', request, &speaker.to_string());
                    format!("I {name} {seconds:?} {}", self.samples(speaker, &sound))
                }
                Order::Ignore { request } => format!("X {}", self.names[&('i', request)]),
                Order::Silence { speaker } => {
                    self.sounds.get_mut(&speaker).unwrap().1.extend([0.0; SILENCE]);
                    continue;
                }
                Order::Forget { speaker, until: Some(until) } => {
                    let (start, samples) = self.sounds.get_mut(&speaker).unwrap();
                    samples.drain(..until - *start);
                    *start = until;
                    continue;
                }
                Order::Forget { speaker, until: None } => {
                    self.sounds.remove(&speaker);
                    continue;
                }
                Order::Show(captions) => format!("W {}", shown(&captions)),
                Order::Fail => "Z".into(),
            };
            answers.push(line);
        }
    }

    fn replay(&mut self, line: &str) -> Vec<String> {
        let mut answers = Vec::new();
        let (time, rest) = line.split_once(' ').unwrap();
        let parts: Vec<&str> = rest.split(' ').collect();
        match (time, &parts[..]) {
            ("#", _) => *self = Self::default(),
            ("G", [is_known, groups, installed, variants]) => {
                let groups = groups.split(';').filter_map(|group| group.split_once('='));
                let groups = groups.map(|(key, languages)| (key.to_owned(), list(languages))).collect();
                let routing = Routing::new(groups, list(installed), pairs(variants));
                self.routing = routing.filter(|_| *is_known == "1");
            }
            ("N", [detects, own, lines]) => {
                let own = (*own != "-").then(|| (*own).to_owned());
                self.captions = Some(Captions::new(*detects == "1", own, lines.parse().unwrap()));
            }
            ("M", [speaker, language]) => {
                self.memory.insert(speaker.parse().unwrap(), (*language).to_owned());
            }
            (time, [kind, rest @ ..]) => self.replay_event(number(time), kind, rest, &mut answers),
            _ => panic!("{line}"),
        }
        answers
    }

    fn replay_event(&mut self, now: f64, kind: &str, rest: &[&str], answers: &mut Vec<String>) {
        let stream = |call: &Self| call.id('s', rest[0]);
        let event = match (kind, rest) {
            ("T", []) => Event::Tick,
            ("S", [key, candidates, languages, variants]) => Event::Started(Route {
                key: (*key).to_owned(),
                candidates: list(candidates),
                languages: list(languages),
                variants: pairs(variants),
            }),
            ("H", [speaker, start, count, is_speaking]) => {
                let (speaker, start, count) =
                    (speaker.parse().unwrap(), start.parse().unwrap(), count.parse().unwrap());
                let samples = (start..start + count).map(|sample: usize| sample as f32);
                self.sounds.entry(speaker).or_default().1.extend(samples);
                Event::Heard { speaker, count, is_speaking: *is_speaking == "1" }
            }
            ("r", [_]) => Event::Ready { stream: stream(self) },
            ("a", [_]) => Event::Reconnected { stream: stream(self) },
            ("s", [_]) => Event::Suspended { stream: stream(self) },
            ("x", [_]) => Event::Failed { stream: stream(self) },
            ("d", [_, events @ ..]) => Event::Decoded { stream: stream(self), events: recognized(events) },
            ("f", [_, events @ ..]) => Event::Finished { stream: stream(self), events: recognized(events) },
            ("l", [model, is_ready]) => Event::Loaded { model: self.id('m', model), is_ready: *is_ready == "1" },
            ("v", [name, answer @ ..]) => {
                let request = self.id('i', name);
                let probabilities: Vec<(&str, f32)> = answer
                    .get(1)
                    .and_then(|pair| pair.split_once('='))
                    .map(|(language, share)| (language, share.parse().unwrap()))
                    .into_iter()
                    .collect();
                let verdict = answer
                    .first()
                    .map(|seconds| Verdict { probabilities: &probabilities, speech_seconds: number(seconds) });
                let speaker = name.split_once('.').unwrap().0.parse().unwrap();
                let (language, routing) = (self.memory.get(&speaker).cloned(), self.routing.take());
                let (language, known) = (language.as_deref(), routing.as_ref());
                self.step(Event::Identified { request, verdict, language, routing: known }, now, answers);
                self.routing = routing;
                return;
            }
            _ => panic!("{kind} {rest:?}"),
        };
        self.step(event, now, answers);
    }
}

fn ordered(mut answers: Vec<String>) -> Vec<String> {
    if answers.iter().any(|answer| answer == "Z") {
        return vec!["Z".into()];
    }
    answers.sort_by_key(|answer| if answer.starts_with('W') { "W".into() } else { answer.clone() });
    answers
}

/// Thirty of several thousand random calls through the Swift that did this before.
#[test]
fn calls_recorded_with_swift_are_repeated() {
    let mut call = Call::default();
    let (mut name, mut lines) = ("", include_str!("calls.txt").lines().enumerate().peekable());
    while let Some((number, line)) = lines.next() {
        let mut expected = Vec::new();
        while let Some((_, answer)) = lines.next_if(|(_, line)| line.starts_with("  ")) {
            expected.push(answer[2..].to_owned());
        }
        name = if line.starts_with('#') { line } else { name };
        assert_eq!(ordered(call.replay(line)), ordered(expected), "call {name}, line {}: {line}", number + 1);
    }
}
