use crate::speech_routing::{push_str, push_u64, read_f64, read_str, read_strs, read_u8, read_u32, read_u64};
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_speech_routing::{Catalog, Installed, Model, ModelEvent, ModelOrder, Models, State, Surroundings};

fn read_flag(rest: &mut &[u8]) -> Option<bool> {
    Some(read_u8(rest)? != 0)
}

fn read_time(rest: &mut &[u8]) -> Option<Option<f64>> {
    let time = read_f64(rest)?;
    Some(time.is_finite().then_some(time))
}

fn read_texts(rest: &mut &[u8]) -> Option<Vec<String>> {
    Some(read_strs(rest)?.into_iter().map(str::to_owned).collect())
}

fn read_models(rest: &mut &[u8]) -> Option<Vec<Model>> {
    let count = read_u32(rest)?;
    if count > rest.len() / 32 {
        return None;
    }
    let models = (0..count).map(|_| {
        Some(Model {
            key: read_str(rest)?.to_owned(),
            id: read_u64(rest)?.cast_signed(),
            version: u32::try_from(read_u32(rest)?).ok()?.cast_signed(),
            bytes: read_u64(rest)?.cast_signed(),
            languages: read_texts(rest)?,
            listed: read_texts(rest)?,
        })
    });
    models.collect()
}

fn read_surroundings(rest: &mut &[u8]) -> Option<Option<Surroundings>> {
    if !read_flag(rest)? {
        return Some(None);
    }
    let (uptime, date, count) = (read_f64(rest)?, read_f64(rest)?, read_u32(rest)?);
    if count > rest.len() / 13 {
        return None;
    }
    let installed = (0..count).map(|_| {
        Some(Installed {
            key: read_str(rest)?.to_owned(),
            id: read_u64(rest)?.cast_signed(),
            has_file: read_flag(rest)?,
        })
    });
    Some(Some(Surroundings {
        uptime,
        date,
        installed: installed.collect::<Option<_>>()?,
        system_languages: read_texts(rest)?,
        languages: read_texts(rest)?,
        detects_language: read_flag(rest)?,
        transcribes_voice: read_flag(rest)?,
        is_paused: read_flag(rest)?,
    }))
}

fn push_order(out: &mut Vec<u8>, order: &ModelOrder) -> Option<()> {
    let (code, id, key) = match order {
        ModelOrder::Publish => (0, None, None),
        ModelOrder::Progress => (1, None, None),
        ModelOrder::Adopt => (2, None, None),
        ModelOrder::StopRefresh => (3, None, None),
        ModelOrder::StopFetch => (4, None, None),
        ModelOrder::DeleteAll => (5, None, None),
        ModelOrder::SetPaused(is_paused) => (6 + u8::from(*is_paused), None, None),
        ModelOrder::Refresh(id) => (8, Some(id), None),
        ModelOrder::Answer { waiter, key } => (9, Some(waiter), key.as_ref()),
        ModelOrder::Fetch { download, key } => (10, Some(download), Some(key)),
        ModelOrder::Unpack { download, key } => (11, Some(download), Some(key)),
        ModelOrder::Store { download, key } => (12, Some(download), Some(key)),
        ModelOrder::Read { reading, key } => (13, Some(reading), Some(key)),
        ModelOrder::Keep(key) => (14, None, Some(key)),
        ModelOrder::Release(key) => (15, None, Some(key)),
        ModelOrder::Forget(key) => (16, None, Some(key)),
    };
    out.push(code);
    push_u64(out, id.copied().unwrap_or_default());
    push_str(out, key.map_or("", String::as_str))
}

pub fn open(mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let is_supported = read_flag(&mut input)?;
            let catalog = Catalog {
                models: read_models(&mut input)?,
                listed_on: read_time(&mut input)?,
                is_of_this_build: read_flag(&mut input)?,
                requested_on: read_time(&mut input)?,
                needs_refresh: read_flag(&mut input)?,
            };
            input.is_empty().then(|| Mutex::new(Models::new(is_supported, catalog)))
        },
    )
}

/// An event, with what is around it when that can matter. The answer is whether the models can be used, and the orders.
pub fn step(mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let models = find::<Mutex<Models>>(read_u64(&mut input)?)?;
        let around = read_surroundings(&mut input)?;
        let event = match read_u8(&mut input)? {
            0 => ModelEvent::Account(read_flag(&mut input)?),
            1 => ModelEvent::Network { is_connected: read_flag(&mut input)?, is_wifi: read_flag(&mut input)? },
            2 => ModelEvent::AutoDownload(read_flag(&mut input)?),
            3 => ModelEvent::Selected { detected_before: read_flag(&mut input)? },
            4 => ModelEvent::Wanted(read_str(&mut input)?),
            5 => ModelEvent::Paused(read_str(&mut input)?),
            6 => ModelEvent::Deleted,
            7 => ModelEvent::TimePassed,
            8 => ModelEvent::RefreshWanted,
            9 => ModelEvent::Listed { refresh: read_u64(&mut input)?, models: Some(read_models(&mut input)?) },
            10 => ModelEvent::Listed { refresh: read_u64(&mut input)?, models: None },
            11 => ModelEvent::Unlisted { refresh: read_u64(&mut input)? },
            12 => ModelEvent::Asked {
                waiter: read_u64(&mut input)?,
                key: read_str(&mut input)?,
                is_explicit: read_flag(&mut input)?,
                waits: read_flag(&mut input)?,
            },
            13 => ModelEvent::Left { waiter: read_u64(&mut input)? },
            14 => ModelEvent::Arrived { download: read_u64(&mut input)?, bytes: read_u64(&mut input)?.cast_signed() },
            15 => ModelEvent::Fetched { download: read_u64(&mut input)?, is_whole: read_flag(&mut input)? },
            16 => ModelEvent::Unpacked { download: read_u64(&mut input)?, is_valid: read_flag(&mut input)? },
            17 => ModelEvent::Stored { download: read_u64(&mut input)?, is_stored: read_flag(&mut input)? },
            18 => ModelEvent::Read { reading: read_u64(&mut input)?, is_valid: read_flag(&mut input)? },
            _ => return None,
        };
        if !input.is_empty() {
            return None;
        }
        let mut models = models.lock().ok()?;
        if let Some(around) = around {
            models.look(around);
        }
        let orders = models.step(event);
        let mut out = vec![u8::from(models.is_available())];
        orders.iter().try_for_each(|order| push_order(&mut out, order))?;
        Some(out)
    })
}

/// The languages as the settings show them, or how far the models that one caption needs have come.
pub fn shown(mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let models = find::<Mutex<Models>>(read_u64(&mut input)?)?;
        let around = read_surroundings(&mut input)?;
        let key = read_str(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        let mut models = models.lock().ok()?;
        if let Some(around) = around {
            models.look(around);
        }
        if !key.is_empty() {
            return Some(models.progress(key).map_or(Vec::new(), |progress| progress.to_le_bytes().into()));
        }
        let mut out = vec![u8::from(models.has_downloads())];
        for status in models.statuses() {
            push_str(&mut out, &status.language)?;
            push_str(&mut out, &status.key)?;
            let (state, progress) = match status.state {
                State::NotDownloaded => (0, 0.0),
                State::Downloading(progress) => (1, progress),
                State::Paused(progress) => (2, progress),
                State::Downloaded => (3, 0.0),
                State::UpdateAvailable => (4, 0.0),
            };
            out.extend([state, u8::from(status.is_downloading), u8::from(status.is_given_up)]);
            push_u64(&mut out, progress.to_bits());
        }
        Some(out)
    })
}

#[cfg(test)]
pub(crate) mod tests {
    use crate::speech_routing::{open_routing, run_codes};
    use loom_bridge::{find, loom_bridge_free};

    const NONE: [u8; 4] = [0; 4];
    const ONE: [u8; 4] = [1, 0, 0, 0];

    pub(crate) fn text(text: &str) -> Vec<u8> {
        [&(text.len() as u32).to_le_bytes()[..], text.as_bytes()].concat()
    }

    fn model(key: &str, id: i64, bytes: i64) -> Vec<u8> {
        let languages = [&ONE[..], &text(key)].concat();
        [&text(key)[..], &id.to_le_bytes(), &ONE, &bytes.to_le_bytes(), &languages, &languages].concat()
    }

    fn around(installed: &[(&str, i64)]) -> Vec<u8> {
        let files = installed.iter().map(|(key, id)| [&text(key)[..], &id.to_le_bytes(), &[1]].concat());
        let count = (installed.len() as u32).to_le_bytes();
        let (uptime, date) = (100f64.to_le_bytes(), 1e6f64.to_le_bytes());
        [&[1][..], &uptime, &date, &count, &files.collect::<Vec<_>>().concat(), &NONE, &NONE, &[1, 0, 0]].concat()
    }

    fn order(code: u8, id: u64, key: &str) -> Vec<u8> {
        [&[code][..], &id.to_le_bytes(), &text(key)].concat()
    }

    pub(crate) fn told(op: u64, input: &[u8]) -> Option<Vec<u8>> {
        let answer = run_codes(op, input);
        let bytes = (answer.id != 0).then(|| find::<Vec<u8>>(answer.id).expect("the answer").to_vec());
        loom_bridge_free(answer.id);
        bytes
    }

    #[track_caller]
    pub(crate) fn told_whole(op: u64, input: &[u8]) -> Vec<u8> {
        for length in 0..input.len() {
            assert_eq!(told(op, &input[..length]), None, "{length} bytes of {input:?}");
        }
        assert_eq!(told(op, &[input, &[0]].concat()), None, "a byte too many after {input:?}");
        told(op, input).expect("an answer")
    }

    #[test]
    fn a_model_is_listed_fetched_kept_and_shown() {
        let never = f64::NAN.to_le_bytes();
        let setup = [&[1][..], &NONE, &never, &[0], &never, &[0]].concat();
        for length in 0..setup.len() {
            assert_eq!(open_routing(2, &setup[..length]).id, 0);
        }
        let models = open_routing(2, &setup).id;
        let tell = |around: &[u8], event: &[&[u8]]| {
            told_whole(5, &[&models.to_le_bytes()[..], around, &event.concat()].concat())
        };
        let (empty, same) = (around(&[]), [0]);
        assert_eq!(tell(&empty, &[&[0, 1]]), [vec![0], order(3, 0, ""), order(0, 0, "")].concat());
        assert_eq!(tell(&empty, &[&[1, 1, 1]]), [vec![0], order(8, 1, "")].concat());

        let list = [&2u32.to_le_bytes()[..], &model("silero-vad", 7, 100), &model("en", 8, 300)].concat();
        let listed = tell(&empty, &[&[9], &1u64.to_le_bytes(), &list]);
        assert_eq!(listed, [vec![1], order(2, 0, ""), order(0, 0, "")].concat());

        let asked = tell(&empty, &[&[12], &5u64.to_le_bytes(), &text("en"), &[1, 1]]);
        assert_eq!(asked, [vec![1], order(10, 2, "silero-vad"), order(0, 0, "")].concat());
        let arrived = tell(&same, &[&[14], &2u64.to_le_bytes(), &50i64.to_le_bytes()]);
        assert_eq!(arrived, [vec![1], order(1, 0, ""), order(0, 0, "")].concat());
        let captions = [&models.to_le_bytes()[..], &same, &text("en")].concat();
        assert_eq!(told_whole(6, &captions), 0.125f64.to_le_bytes());

        let fetched = tell(&empty, &[&[15], &2u64.to_le_bytes(), &[1]]);
        assert_eq!(fetched, [vec![1], order(1, 0, ""), order(11, 2, "silero-vad")].concat());
        let unpacked = tell(&empty, &[&[16], &2u64.to_le_bytes(), &[1]]);
        assert_eq!(unpacked, [vec![1], order(12, 2, "silero-vad")].concat());
        let stored = tell(&around(&[("silero-vad", 7)]), &[&[17], &2u64.to_le_bytes(), &[1]]);
        assert_eq!(stored, [vec![1], order(4, 0, ""), order(10, 3, "en"), order(0, 0, "")].concat());

        let shown = told_whole(6, &[&models.to_le_bytes()[..], &around(&[("silero-vad", 7)]), &text("")].concat());
        assert_eq!(shown, [&[1][..], &text("en"), &text("en"), &[0, 0, 0], &0f64.to_le_bytes()].concat());

        let both = around(&[("silero-vad", 7), ("en", 8)]);
        for (event, next) in [(15, [order(1, 0, ""), order(11, 3, "en")].concat()), (16, order(12, 3, "en"))] {
            assert_eq!(tell(&same, &[&[event], &3u64.to_le_bytes(), &[1]]), [vec![1], next].concat());
        }
        let stored = tell(&both, &[&[17], &3u64.to_le_bytes(), &[1]]);
        assert_eq!(stored, [vec![1], order(4, 0, ""), order(14, 0, "en"), order(9, 5, "en"), order(0, 0, "")].concat());
        assert_eq!(tell(&same, &[&[13], &5u64.to_le_bytes()]), [1]);

        let deleted = [vec![1], order(7, 0, ""), order(15, 0, "en"), order(5, 0, ""), order(0, 0, "")].concat();
        assert_eq!(tell(&both, &[&[6]]), deleted);
        assert!(loom_bridge_free(models));
        assert_eq!(told(6, &captions), None);
    }
}
