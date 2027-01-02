use std::collections::HashMap;
use telegram_speech_routing::{Catalog, Installed, Model, ModelEvent, ModelOrder, Models, State, Surroundings};

const START: f64 = 800_001_000.0;

fn words(text: &str, mark: char) -> Vec<&str> {
    text.split(mark).filter(|word| !word.is_empty()).collect()
}

fn strings(text: &str) -> Vec<String> {
    words(text, ',').into_iter().map(str::to_owned).collect()
}

fn catalog(text: &str) -> Vec<Model> {
    let models = words(text, ';').into_iter().map(|model| {
        let parts: Vec<&str> = model.split(':').collect();
        Model {
            key: parts[0].into(),
            id: parts[1].parse().unwrap(),
            version: parts[2].parse().unwrap(),
            bytes: parts[3].parse().unwrap(),
            languages: strings(parts[0]),
            listed: strings(parts[4]),
        }
    });
    models.collect()
}

#[derive(Default)]
struct Replay {
    models: Option<Models>,
    around: Surroundings,
    skew: f64,
    names: HashMap<String, u64>,
    given: Vec<ModelOrder>,
    wanted: Vec<String>,
    shown: String,
    is_open: bool,
}

impl Replay {
    fn models(&mut self) -> &mut Models {
        self.models.as_mut().expect("the models")
    }

    fn open(&mut self, line: &str) {
        let parts: Vec<&str> = line.split('|').collect();
        let time = |text: &str| Some(START - text.parse::<f64>().ok()?);
        let catalog = Catalog {
            models: catalog(parts[1]),
            listed_on: time(parts[2]),
            is_of_this_build: parts[3] == "1",
            requested_on: time(parts[4]),
            needs_refresh: parts[5] == "1",
        };
        *self = Self { models: Some(Models::new(parts[0] == "1", catalog)), ..Self::default() };
    }

    fn look(&mut self, line: &str) {
        let parts: Vec<&str> = line.split('|').collect();
        let installed = words(parts[1], ';').into_iter().map(|one| {
            let parts: Vec<&str> = one.split(':').collect();
            Installed { key: parts[0].into(), id: parts[1].parse().unwrap(), has_file: parts[2] == "1" }
        });
        self.around = Surroundings {
            installed: installed.collect(),
            system_languages: strings(parts[2]),
            languages: strings(parts[3]),
            detects_language: &parts[4][0..1] == "1",
            transcribes_voice: &parts[4][1..2] == "1",
            is_paused: &parts[4][2..3] == "1",
            ..self.around
        };
        self.skew = parts[0].parse().unwrap();
    }

    fn step(&mut self, line: &str) {
        let parts: Vec<&str> = line.split(' ').collect();
        self.around.uptime = parts[0].parse::<f64>().unwrap() / 100.0;
        self.around.date = 800_000_000.0 + self.around.uptime + self.skew;
        let around = self.around.clone();
        self.models().look(around);
        let is = |place: usize| parts[place] == "1";
        let id = |place: usize| self.names[parts[place]];
        let waiter = |place: usize| parts[place][1..].parse().unwrap();
        let event = match parts[1] {
            "account" => ModelEvent::Account(is(2)),
            "network" => ModelEvent::Network { is_connected: is(2), is_wifi: is(3) },
            "alone" => ModelEvent::AutoDownload(is(2)),
            "selected" => ModelEvent::Selected { detected_before: is(2) },
            "wanted" => ModelEvent::Wanted(parts[2]),
            "paused" => ModelEvent::Paused(parts[2]),
            "deleted" => ModelEvent::Deleted,
            "minute" => ModelEvent::TimePassed,
            "refresh" => ModelEvent::RefreshWanted,
            "listed" => ModelEvent::Listed { refresh: id(2), models: (parts[3] != "-").then(|| catalog(parts[3])) },
            "unlisted" => ModelEvent::Unlisted { refresh: id(2) },
            "asked" => ModelEvent::Asked { waiter: waiter(2), key: parts[3], is_explicit: is(4), waits: is(5) },
            "left" => ModelEvent::Left { waiter: waiter(2) },
            "arrived" => ModelEvent::Arrived { download: id(2), bytes: parts[3].parse().unwrap() },
            "fetched" => ModelEvent::Fetched { download: id(2), is_whole: is(3) },
            "unpacked" => ModelEvent::Unpacked { download: id(2), is_valid: is(3) },
            "stored" => ModelEvent::Stored { download: id(2), is_stored: is(3) },
            "read" => ModelEvent::Read { reading: id(2), is_valid: is(3) },
            other => panic!("{other}"),
        };
        let orders = self.models().step(event);
        self.given.extend(orders);
        self.is_open = true;
    }

    fn want(&mut self, line: &str) {
        let parts: Vec<&str> = line.split(' ').collect();
        let id = self.given.iter().find_map(|order| match order {
            ModelOrder::Refresh(id) if parts[0] == "R" => Some(*id),
            ModelOrder::Fetch { download, key } if parts[0] == "F" && key == parts[2] => Some(*download),
            ModelOrder::Read { reading, key } if parts[0] == "r" && key == parts[2] => Some(*reading),
            _ => None,
        });
        if let Some(id) = id {
            self.names.insert(parts[1].into(), id);
        }
        self.wanted.push(line.into());
    }

    fn orders(&mut self) -> Vec<String> {
        let name = |kind: &str, id: u64| {
            let name = self.names.iter().find(|(name, known)| **known == id && name.starts_with(kind));
            name.map_or_else(|| format!("{kind}?"), |(name, _)| name.clone())
        };
        let mut orders: Vec<String> = self
            .given
            .drain(..)
            .map(|order| match order {
                ModelOrder::Refresh(id) => format!("R {}", name("f", id)),
                ModelOrder::StopRefresh => "s".into(),
                ModelOrder::Adopt => "A".into(),
                ModelOrder::Fetch { download, key } => format!("F {} {key}", name("d", download)),
                ModelOrder::StopFetch => "C".into(),
                ModelOrder::Unpack { download, key } => format!("U {} {key}", name("d", download)),
                ModelOrder::Store { download, key } => format!("S {} {key}", name("d", download)),
                ModelOrder::Read { reading, key } => format!("r {} {key}", name("g", reading)),
                ModelOrder::Keep(key) => format!("K {key}"),
                ModelOrder::Release(key) => format!("L {key}"),
                ModelOrder::Forget(key) => format!("f {key}"),
                ModelOrder::DeleteAll => "X".into(),
                ModelOrder::SetPaused(is_paused) => format!("z {}", u8::from(is_paused)),
                ModelOrder::Answer { waiter, key } => format!("a w{waiter} {}", u8::from(key.is_some())),
                ModelOrder::Progress => "p".into(),
                ModelOrder::Publish => "P".into(),
            })
            .collect();
        orders.sort();
        orders.dedup_by(|one, other| one == other && one.len() == 1);
        orders
    }

    fn screen(&mut self) -> String {
        let models = self.models();
        let statuses = models.statuses().into_iter().map(|status| {
            let state = match status.state {
                State::NotDownloaded => "n".into(),
                State::Downloading(progress) => format!("d{:x}", progress.to_bits()),
                State::Paused(progress) => format!("p{:x}", progress.to_bits()),
                State::Downloaded => "o".into(),
                State::UpdateAvailable => "u".into(),
            };
            let (is_downloading, is_given_up) = (u8::from(status.is_downloading), u8::from(status.is_given_up));
            format!("{}:{}:{state}:{is_downloading}{is_given_up}", status.language, status.key)
        });
        let statuses = statuses.collect::<Vec<_>>().join(";");
        let progress = ["de,fr", "en,es,pt", "en,ru", "ja", "no", "uk"]
            .into_iter()
            .filter_map(|key| Some(format!("{key}={:x}", models.progress(key)?.to_bits())));
        let progress = progress.collect::<Vec<_>>().join(";");
        format!("{}{} {statuses}|{progress}", u8::from(models.is_available()), u8::from(models.has_downloads()))
    }

    fn close(&mut self, place: &str) {
        if !std::mem::take(&mut self.is_open) {
            return;
        }
        let orders = self.orders();
        self.wanted.sort();
        self.wanted.dedup_by(|one, other| one == other && one.len() == 1);
        assert_eq!(orders, std::mem::take(&mut self.wanted), "the orders of {place}");
        let screen = self.screen();
        assert_eq!(screen, self.shown, "what is shown after {place}");
    }
}

/// Some of several thousand random runs of the Swift that did this before.
#[test]
fn the_models_go_the_way_they_went_in_swift() {
    let mut replay = Replay::default();
    let (mut run, mut place, mut next) = ("", String::new(), None);
    for (number, line) in include_str!("models.txt").lines().enumerate() {
        match line.split_at(1) {
            ("~", name) => {
                replay.close(&place);
                run = name;
            }
            ("#", line) => replay.open(line),
            ("@", line) => next = Some(line),
            ("=", line) => replay.shown = line.into(),
            (" ", line) => replay.want(line),
            _ => {
                if !line.contains(" stored ") {
                    replay.close(&place);
                }
                if let Some(line) = next.take() {
                    replay.look(line);
                }
                place = format!("run {run}, line {}: {line}", number + 1);
                replay.step(line);
            }
        }
    }
    replay.close(&place);
}
