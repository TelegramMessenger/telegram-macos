use loom_bridge::find;
use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, PoisonError};

const WINDOW: f64 = 60.0;
const MAXIMUM_FAILURES: usize = 8;
const MAXIMUM_POISONED: usize = 256;
const GENERATIONS_TO_POISON: usize = 2;
const DIGEST_BYTES: usize = 32;

const FAILURES: u8 = 0;
const ALLOWS: u8 = 1;
const CONTAINS: u8 = 2;
const WORK: u8 = 3;
const PRESENT: u8 = 4;
const RECORD: u8 = 5;
const QUARANTINE: u8 = 6;

type Key = (String, String);
type Attempts = HashMap<Key, HashSet<String>>;

struct Poisoned {
    scope: String,
    bytes: u64,
    digest: Vec<u8>,
    generations: Vec<String>,
}

struct Failure {
    key: Key,
    time: f64,
    suspect: Option<String>,
}

#[derive(Default)]
pub struct Recovery {
    poisoned: Vec<Poisoned>,
    failures: Vec<Failure>,
    work: Attempts,
    live: Attempts,
}

struct Event<'a> {
    kind: u8,
    flag: bool,
    now: f64,
    generation: u64,
    bytes: u64,
    scope: &'a str,
    attempt: &'a str,
    digest: &'a [u8],
}

fn number(input: &mut &[u8]) -> Option<u64> {
    let (head, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(u64::from_le_bytes(*head))
}

fn counted<'a>(input: &mut &'a [u8]) -> Option<&'a [u8]> {
    let (head, rest) = input.split_first_chunk::<4>()?;
    let (value, rest) = rest.split_at_checked(usize::try_from(u32::from_le_bytes(*head)).ok()?)?;
    *input = rest;
    Some(value)
}

fn parse(input: &[u8]) -> Option<Event<'_>> {
    let [kind, flag @ (0 | 1), rest @ ..] = input else {
        return None;
    };
    let mut rest = rest;
    let event = Event {
        kind: *kind,
        flag: *flag == 1,
        now: Some(f64::from_bits(number(&mut rest)?)).filter(|now| now.is_finite())?,
        generation: number(&mut rest)?,
        bytes: number(&mut rest)?,
        scope: std::str::from_utf8(counted(&mut rest)?).ok()?,
        attempt: std::str::from_utf8(counted(&mut rest)?).ok()?,
        digest: counted(&mut rest).filter(|digest| digest.is_empty() || digest.len() == DIGEST_BYTES)?,
    };
    rest.is_empty().then_some(event)
}

impl Event<'_> {
    fn key(&self) -> Key {
        let generation = if self.generation > 0 {
            self.generation.to_string()
        } else {
            self.attempt.to_owned()
        };
        (self.scope.to_owned(), generation)
    }
}

fn mark(map: &mut Attempts, event: &Event) {
    if event.generation == 0 {
        return;
    }
    let key = event.key();
    if event.flag {
        map.entry(key).or_default().insert(event.attempt.to_owned());
    } else if let Some(attempts) = map.get_mut(&key) {
        attempts.remove(event.attempt);
        if attempts.is_empty() {
            map.remove(&key);
        }
    }
}

fn sole<'a>(map: &'a Attempts, key: &Key) -> Option<&'a String> {
    map.get(key).filter(|attempts| attempts.len() == 1)?.iter().next()
}

impl Recovery {
    fn answer(&mut self, event: &Event) -> Option<u8> {
        let recent = |failure: &Failure| event.now - failure.time < WINDOW;
        match event.kind {
            FAILURES => return u8::try_from(self.failures.len()).ok(),
            ALLOWS => {
                return Some(u8::from(
                    self.failures.iter().filter(|failure| recent(failure)).count() < MAXIMUM_FAILURES,
                ));
            }
            CONTAINS => return Some(self.contains(event)),
            WORK => mark(&mut self.work, event),
            PRESENT => mark(&mut self.live, event),
            RECORD => self.record(event),
            QUARANTINE if !event.digest.is_empty() => self.poison(
                event,
                Event {
                    generation: 0,
                    ..*event
                }
                .key()
                .1,
            ),
            _ => return None,
        }
        Some(0)
    }

    fn contains(&self, event: &Event) -> u8 {
        let mut candidates = self.poisoned.iter().filter(|held| {
            held.scope == event.scope && held.bytes == event.bytes && held.generations.len() >= GENERATIONS_TO_POISON
        });
        if event.digest.is_empty() {
            return candidates.next().map_or(0, |_| 2);
        }
        u8::from(candidates.any(|held| held.digest == event.digest))
    }

    fn record(&mut self, event: &Event) {
        let key = event.key();
        self.failures.retain(|failure| event.now - failure.time < WINDOW);
        let previous = self.failures.iter().find(|failure| failure.key == key);
        let is_new = previous.is_none();
        let suspect = match previous {
            Some(previous) => previous.suspect.clone(),
            None => sole(&self.live, &key)
                .filter(|attempt| sole(&self.work, &key) == Some(*attempt))
                .cloned(),
        };
        self.work.remove(&key);
        self.live.remove(&key);
        if !event.digest.is_empty() && (!event.flag || suspect.as_deref() == Some(event.attempt)) {
            self.poison(event, key.1.clone());
        }
        if is_new {
            self.failures.push(Failure {
                key,
                time: event.now,
                suspect,
            });
        }
        self.failures
            .drain(..self.failures.len().saturating_sub(MAXIMUM_FAILURES));
    }

    fn poison(&mut self, event: &Event, generation: String) {
        let found = self
            .poisoned
            .iter()
            .position(|held| held.scope == event.scope && held.digest == event.digest);
        let mut generations = found.map_or_else(Vec::new, |at| self.poisoned.remove(at).generations);
        if !generations.contains(&generation) {
            generations.push(generation);
        }
        generations.drain(..generations.len().saturating_sub(GENERATIONS_TO_POISON));
        self.poisoned.push(Poisoned {
            scope: event.scope.to_owned(),
            bytes: event.bytes,
            digest: event.digest.to_vec(),
            generations,
        });
        self.poisoned
            .drain(..self.poisoned.len().saturating_sub(MAXIMUM_POISONED));
    }
}

pub fn step(id: u64, input: &[u8]) -> Option<Vec<u8>> {
    let event = parse(input)?;
    let held = find::<Mutex<Recovery>>(id)?;
    let answer = held.lock().unwrap_or_else(PoisonError::into_inner).answer(&event)?;
    Some(vec![answer])
}

#[cfg(test)]
mod tests {
    use crate::helper_rules::rules;

    #[derive(Clone, Copy)]
    struct Sent<'a> {
        kind: u8,
        flag: u8,
        now: f64,
        generation: u64,
        bytes: u64,
        scope: &'a str,
        attempt: &'a str,
        digest: &'a [u8],
    }

    const BASE: Sent<'static> = Sent {
        kind: 0,
        flag: 0,
        now: 100.0,
        generation: 0,
        bytes: 0,
        scope: "s",
        attempt: "a",
        digest: &[],
    };

    fn message(sent: Sent) -> Vec<u8> {
        let mut input = vec![59, sent.kind, sent.flag];
        for number in [sent.now.to_bits(), sent.generation, sent.bytes] {
            input.extend(number.to_le_bytes());
        }
        for field in [sent.scope.as_bytes(), sent.attempt.as_bytes(), sent.digest] {
            input.extend((field.len() as u32).to_le_bytes());
            input.extend_from_slice(field);
        }
        input
    }

    fn open() -> u64 {
        let text = format!("{:?}", rules(0, &[58]));
        text.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap()
    }

    fn raw(id: u64, input: &[u8]) -> Option<u8> {
        let answer = rules(id, input);
        if answer.state != 0 {
            return None;
        }
        let text = format!("{answer:?}");
        let held = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        loom_bridge::find::<Vec<u8>>(held)?.first().copied()
    }

    fn send(id: u64, sent: Sent) -> u8 {
        raw(id, &message(sent)).unwrap()
    }

    fn digest(name: u32) -> [u8; 32] {
        let mut digest = [0; 32];
        digest[..4].copy_from_slice(&name.to_le_bytes());
        digest
    }

    fn poisoned(id: u64, name: u32, bytes: u64) -> u8 {
        send(
            id,
            Sent {
                kind: 2,
                bytes,
                digest: &digest(name),
                ..BASE
            },
        )
    }

    fn record(id: u64, name: u32, generation: u64, now: f64) {
        let digest = digest(name);
        send(
            id,
            Sent {
                kind: 5,
                generation,
                now,
                bytes: 7,
                digest: &digest,
                ..BASE
            },
        );
    }

    fn fail(id: u64, generation: u64, now: f64) {
        send(
            id,
            Sent {
                kind: 5,
                generation,
                now,
                ..BASE
            },
        );
    }

    #[test]
    fn widget_content_is_poisoned_by_a_second_generation_and_only_in_its_scope_and_size() {
        let id = open();
        record(id, 1, 1, 100.0);
        assert_eq!(poisoned(id, 1, 7), 0);
        record(id, 1, 1, 100.0);
        assert_eq!(poisoned(id, 1, 7), 0);
        record(id, 1, 2, 100.0);
        assert_eq!(poisoned(id, 1, 7), 1);
        assert_eq!(poisoned(id, 2, 7), 0);
        assert_eq!(poisoned(id, 1, 8), 0);
        assert_eq!(
            send(
                id,
                Sent {
                    kind: 2,
                    bytes: 7,
                    ..BASE
                }
            ),
            2
        );
        assert_eq!(
            send(
                id,
                Sent {
                    kind: 2,
                    bytes: 8,
                    ..BASE
                }
            ),
            0
        );
        assert_eq!(
            send(
                id,
                Sent {
                    kind: 2,
                    bytes: 7,
                    scope: "t",
                    digest: &digest(1),
                    ..BASE
                }
            ),
            0
        );
        record(id, 1, 3, 100.0);
        assert_eq!(poisoned(id, 1, 7), 1);
        for name in ["x", "y"] {
            send(
                id,
                Sent {
                    kind: 6,
                    attempt: name,
                    bytes: 7,
                    digest: &digest(5),
                    ..BASE
                },
            );
        }
        assert_eq!(poisoned(id, 5, 7), 1);
        let kills = open();
        for i in 0..8u32 {
            send(
                kills,
                Sent {
                    kind: 6,
                    attempt: "k",
                    bytes: 7,
                    digest: &digest(100 + i),
                    ..BASE
                },
            );
        }
        assert_eq!(
            (send(kills, BASE), send(kills, Sent { kind: 1, ..BASE })),
            (0, 1)
        );
    }

    #[test]
    fn widget_content_keeps_the_last_256_poisoned_entries() {
        let id = open();
        let twice = |name: u32| (1..=2).for_each(|generation| record(id, name, generation, 100.0));
        (0..256).for_each(twice);
        assert_eq!(poisoned(id, 0, 7), 1);
        twice(256);
        assert_eq!(poisoned(id, 0, 7), 0);
        assert_eq!(poisoned(id, 1, 7), 1);
        assert_eq!(poisoned(id, 256, 7), 1);
    }

    #[test]
    fn widget_restarts_stop_at_8_failures_within_60_seconds() {
        let id = open();
        let allows = |now: f64| send(id, Sent { kind: 1, now, ..BASE });
        (1..=7).for_each(|generation| fail(id, generation, 100.0));
        assert_eq!((allows(100.0), send(id, BASE)), (1, 7));
        fail(id, 7, 100.0);
        assert_eq!(send(id, BASE), 7);
        fail(id, 8, 100.0);
        assert_eq!((allows(159.75), send(id, BASE)), (0, 8));
        assert_eq!(allows(160.0), 1);
        fail(id, 9, 100.0);
        assert_eq!(send(id, BASE), 8);
        fail(id, 10, 159.75);
        assert_eq!(send(id, BASE), 8);
        fail(id, 11, 160.0);
        assert_eq!(send(id, BASE), 2);
    }

    #[test]
    fn widget_failure_blames_only_the_sole_running_attempt() {
        let run = |live: &[&str], work: &[&str]| {
            let id = open();
            for generation in [1, 2] {
                for (kind, names) in [(4, live), (3, work)] {
                    for name in names {
                        send(
                            id,
                            Sent {
                                kind,
                                flag: 1,
                                generation,
                                attempt: name,
                                ..BASE
                            },
                        );
                    }
                }
                let digest = digest(1);
                send(
                    id,
                    Sent {
                        kind: 5,
                        flag: 1,
                        generation,
                        bytes: 7,
                        digest: &digest,
                        ..BASE
                    },
                );
            }
            poisoned(id, 1, 7)
        };
        assert_eq!(run(&["a"], &["a"]), 1);
        assert_eq!(run(&["a", "b"], &["a"]), 0);
        assert_eq!(run(&["a"], &["a", "b"]), 0);
        assert_eq!(run(&["a"], &[]), 0);
        assert_eq!(run(&[], &["a"]), 0);
        assert_eq!(run(&["b"], &["b"]), 0);
        assert_eq!(run(&["b"], &["a"]), 0);
        assert_eq!(run(&["a"], &["b"]), 0);
        assert_eq!(run(&["a", "b", "c"], &["a", "b", "c"]), 0);
        for (live, work, order) in [
            (&["a", "b"][..], &["a", "b"][..], &["b", "a"][..]),
            (&["a", "b"][..], &["a", "b"][..], &["a", "b"][..]),
            (&["a", "b"][..], &["a"][..], &["b", "a"][..]),
        ] {
            let id = open();
            for generation in [1, 2] {
                for name in live {
                    send(
                        id,
                        Sent {
                            kind: 4,
                            flag: 1,
                            generation,
                            attempt: name,
                            ..BASE
                        },
                    );
                }
                for name in work {
                    send(
                        id,
                        Sent {
                            kind: 3,
                            flag: 1,
                            generation,
                            attempt: name,
                            ..BASE
                        },
                    );
                }
                for (index, name) in order.iter().enumerate() {
                    let digest = digest(index as u32 + 1);
                    send(
                        id,
                        Sent {
                            kind: 5,
                            flag: 1,
                            generation,
                            attempt: name,
                            bytes: 7,
                            digest: &digest,
                            ..BASE
                        },
                    );
                }
            }
            assert_eq!((poisoned(id, 1, 7), poisoned(id, 2, 7)), (0, 0));
        }
        let attr = open();
        for kind in [4, 3] {
            send(
                attr,
                Sent {
                    kind,
                    flag: 1,
                    generation: 1,
                    attempt: "h",
                    ..BASE
                },
            );
        }
        for name in ["x", "y"] {
            send(
                attr,
                Sent {
                    kind: 6,
                    attempt: name,
                    bytes: 7,
                    digest: &digest(9),
                    ..BASE
                },
            );
        }
        assert_eq!(poisoned(attr, 9, 7), 1);
        for _ in 0..2 {
            send(
                attr,
                Sent {
                    kind: 5,
                    flag: 1,
                    generation: 1,
                    attempt: "h",
                    bytes: 7,
                    digest: &digest(10),
                    ..BASE
                },
            );
        }
        assert_eq!(poisoned(attr, 10, 7), 0);
        let deferred = open();
        for generation in [1, 2] {
            for (kind, flag) in [(4, 1), (3, 1), (3, 1)] {
                send(
                    deferred,
                    Sent {
                        kind,
                        flag,
                        generation,
                        attempt: "d",
                        ..BASE
                    },
                );
            }
            let digest = digest(11);
            send(
                deferred,
                Sent {
                    kind: 5,
                    flag: 1,
                    generation,
                    attempt: "d",
                    bytes: 7,
                    digest: &digest,
                    ..BASE
                },
            );
        }
        assert_eq!(poisoned(deferred, 11, 7), 1);
        let id = open();
        for generation in [1, 2] {
            for name in ["a", "b"] {
                for kind in [4, 3] {
                    send(
                        id,
                        Sent {
                            kind,
                            flag: 1,
                            generation,
                            attempt: name,
                            ..BASE
                        },
                    );
                }
            }
            for kind in [4, 3] {
                send(
                    id,
                    Sent {
                        kind,
                        generation,
                        attempt: "b",
                        ..BASE
                    },
                );
            }
            let digest = digest(1);
            send(
                id,
                Sent {
                    kind: 5,
                    flag: 1,
                    generation,
                    bytes: 7,
                    digest: &digest,
                    ..BASE
                },
            );
        }
        assert_eq!(poisoned(id, 1, 7), 1);
    }

    #[test]
    fn widget_recovery_messages_outside_their_shape_are_refused() {
        let id = open();
        let digest = digest(1);
        let good = message(Sent {
            kind: 5,
            generation: 1,
            digest: &digest,
            ..BASE
        });
        for cut in 0..good.len() {
            assert_eq!(raw(id, &good[..cut]), None, "{cut}");
        }
        assert_eq!(raw(id, &[&good[..], &[0]].concat()), None);
        for sent in [
            Sent { kind: 7, ..BASE },
            Sent { flag: 2, ..BASE },
            Sent { now: f64::NAN, ..BASE },
            Sent {
                now: f64::INFINITY,
                ..BASE
            },
            Sent {
                kind: 5,
                digest: &digest[..31],
                ..BASE
            },
            Sent {
                kind: 5,
                digest: &[0; 33],
                ..BASE
            },
            Sent { kind: 6, ..BASE },
        ] {
            assert_eq!(raw(id, &message(sent)), None);
        }
        assert_eq!(send(id, BASE), 0);
        assert_eq!(
            send(
                id,
                Sent {
                    kind: 5,
                    digest: &digest,
                    ..BASE
                }
            ),
            0
        );
        assert_eq!(raw(0, &message(BASE)), None);
        assert!(loom_bridge::loom_bridge_free(id));
        assert_eq!(raw(id, &message(BASE)), None);
    }
}
