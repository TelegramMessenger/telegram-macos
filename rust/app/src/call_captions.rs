use crate::speech_routing::{
    push_str, push_strs, push_u32, read_f64, read_pairs, read_route, read_shares, read_str, read_u8, read_u32,
};
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_caption_wire::decode_events;
use telegram_speech_routing::{Caption, Captions, Event, Order, Route, Routing, SILENCE, Sound, Verdict};

fn read_u64(rest: &mut &[u8]) -> Option<u64> {
    let (head, tail) = rest.split_first_chunk()?;
    *rest = tail;
    Some(u64::from_le_bytes(*head))
}

fn read_speaker(rest: &mut &[u8]) -> Option<u32> {
    read_u32(rest)?.try_into().ok()
}

fn read_known<'a>(rest: &mut &'a [u8]) -> Option<Option<&'a str>> {
    let is_known = read_u8(rest)? != 0;
    let text = read_str(rest)?;
    Some(is_known.then_some(text))
}

fn push_u64(out: &mut Vec<u8>, number: u64) {
    out.extend(number.to_le_bytes());
}

fn push_sound(out: &mut Vec<u8>, speaker: u32, sound: &Sound) -> Option<()> {
    out.extend(speaker.to_le_bytes());
    push_u32(out, sound.ranges().len())?;
    for range in sound.ranges() {
        push_u64(out, range.start as u64);
        push_u64(out, range.end as u64);
    }
    Some(())
}

fn push_order(out: &mut Vec<u8>, order: &Order) -> Option<()> {
    match order {
        Order::Load { model, key } => {
            out.push(0);
            push_u64(out, *model);
            push_str(out, key)?;
        }
        Order::Unload { model } => {
            out.push(1);
            push_u64(out, *model);
        }
        Order::Open { stream, model, languages } => {
            out.push(2);
            push_u64(out, *stream);
            push_u64(out, *model);
            push_strs(out, languages)?;
        }
        Order::Decode { stream, speaker, sound } => {
            out.push(3);
            push_u64(out, *stream);
            push_sound(out, *speaker, sound)?;
        }
        Order::Finish { stream } => {
            out.push(4);
            push_u64(out, *stream);
        }
        Order::Close { stream } => {
            out.push(5);
            push_u64(out, *stream);
        }
        Order::Recall { speaker } => {
            out.push(6);
            out.extend(speaker.to_le_bytes());
        }
        Order::Remember { speaker, language } => {
            out.push(7);
            out.extend(speaker.to_le_bytes());
            push_str(out, language)?;
        }
        Order::Identify { request, speaker, sound, seconds } => {
            out.push(8);
            push_u64(out, *request);
            push_u64(out, seconds.to_bits());
            push_sound(out, *speaker, sound)?;
        }
        Order::Ignore { request } => {
            out.push(9);
            push_u64(out, *request);
        }
        Order::Silence { speaker } => {
            out.push(10);
            out.extend(speaker.to_le_bytes());
            push_u32(out, SILENCE)?;
        }
        Order::Forget { speaker, until } => {
            out.push(11);
            out.extend(speaker.to_le_bytes());
            push_u64(out, until.map_or(u64::MAX, |until| until as u64));
        }
        Order::Show(captions) => {
            out.push(12);
            push_u32(out, captions.len())?;
            for Caption { id, speaker, text, is_final, .. } in captions {
                out.extend(id.to_le_bytes());
                out.extend(speaker.to_le_bytes());
                out.push(u8::from(*is_final));
                push_str(out, text)?;
            }
        }
        Order::Fail => out.push(13),
    }
    Some(())
}

pub fn open(mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let (detects_language, lines) = (read_u8(&mut input)? != 0, read_u8(&mut input)?);
            let own_language = read_known(&mut input)?.map(str::to_owned);
            input.is_empty().then(|| Mutex::new(Captions::new(detects_language, own_language, lines.into())))
        },
    )
}

pub fn step(mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let captions = find::<Mutex<Captions>>(read_u64(&mut input)?)?;
        let (now, kind) = (read_f64(&mut input)?, read_u8(&mut input)?);
        let (probabilities, routing);
        let event = match kind {
            0 => {
                let route = read_route(&mut input)?;
                let variants = read_pairs(&mut input)?.into_iter().map(|(key, code)| (key.to_owned(), code.to_owned()));
                Event::Started(Route { variants: variants.collect(), ..route })
            }
            1 => {
                let (speaker, count) = (read_speaker(&mut input)?, read_u32(&mut input)?);
                Event::Heard { speaker, count, is_speaking: read_u8(&mut input)? != 0 }
            }
            2 => {
                let (speaker, language) = (read_speaker(&mut input)?, read_known(&mut input)?);
                routing = find::<Routing>(read_u64(&mut input)?);
                Event::Recalled { speaker, language, routing: routing.as_deref() }
            }
            3 => {
                let (request, language) = (read_u64(&mut input)?, read_known(&mut input)?);
                routing = find::<Routing>(read_u64(&mut input)?);
                let verdict = if read_u8(&mut input)? == 0 {
                    None
                } else {
                    let speech_seconds = read_f64(&mut input)?;
                    probabilities = read_shares(&mut input)?;
                    Some(Verdict { probabilities: &probabilities, speech_seconds })
                };
                Event::Identified { request, verdict, language, routing: routing.as_deref() }
            }
            4 => Event::Loaded { model: read_u64(&mut input)?, is_ready: read_u8(&mut input)? != 0 },
            5 => Event::Ready { stream: read_u64(&mut input)? },
            6 => Event::Suspended { stream: read_u64(&mut input)? },
            7 => Event::Reconnected { stream: read_u64(&mut input)? },
            8 => Event::Failed { stream: read_u64(&mut input)? },
            9 => Event::Decoded { stream: read_u64(&mut input)?, events: decode_events(std::mem::take(&mut input))? },
            10 => Event::Finished { stream: read_u64(&mut input)?, events: decode_events(std::mem::take(&mut input))? },
            11 => Event::Tick,
            _ => return None,
        };
        if !input.is_empty() {
            return None;
        }
        let orders = captions.lock().ok()?.step(event, now);
        let mut out = Vec::new();
        orders.iter().try_for_each(|order| push_order(&mut out, order))?;
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use crate::speech_routing::{open_routing, run_codes};
    use loom_bridge::{find, loom_bridge_free};
    use telegram_caption_wire::{Event, Word, encode_events};

    fn event(call: u64, kind: u8, rest: &[&[u8]]) -> Vec<u8> {
        [&call.to_le_bytes()[..], &1f64.to_le_bytes(), &[kind], &rest.concat()].concat()
    }

    fn text(text: &str) -> Vec<u8> {
        [&(text.len() as u32).to_le_bytes()[..], text.as_bytes()].concat()
    }

    fn told(input: &[u8]) -> Option<Vec<u8>> {
        let answer = run_codes(4, input);
        let bytes = (answer.id != 0).then(|| find::<Vec<u8>>(answer.id).expect("the orders").to_vec());
        loom_bridge_free(answer.id);
        bytes
    }

    #[track_caller]
    fn told_whole(input: &[u8]) -> Vec<u8> {
        for length in 0..input.len() {
            assert_eq!(told(&input[..length]), None, "{length} bytes of {input:?}");
        }
        assert_eq!(told(&[input, &[0]].concat()), None, "a byte too many after {input:?}");
        told(input).expect("orders")
    }

    #[test]
    fn a_call_is_followed_until_it_is_closed() {
        let setup = [&[1, 2, 0][..], &text("")].concat();
        for length in 0..setup.len() {
            assert_eq!(open_routing(1, &setup[..length]).id, 0);
        }
        let call = open_routing(1, &setup).id;
        let (none, one, speaker) = (0u32.to_le_bytes(), 1u32.to_le_bytes(), 7u32.to_le_bytes());
        let route = [&text("a")[..], &none, &one, &text("en"), &none].concat();
        assert_eq!(told_whole(&event(call, 0, &[&route])), []);

        let orders = told_whole(&event(call, 1, &[&speaker, &960u32.to_le_bytes(), &[1]]));
        let (stream, starting) = (1u64.to_le_bytes(), 0u64.to_le_bytes());
        let (open, recall) =
            ([&[2][..], &stream, &starting, &one, &text("en")].concat(), [&[6][..], &speaker].concat());
        assert_eq!(orders, [open, recall].concat());

        let routing = open_routing(0, &[&one[..], &text("b"), &one, &text("de"), &none, &none].concat()).id;
        let recalled = event(call, 2, &[&speaker, &[1], &text("de"), &routing.to_le_bytes()]);
        assert_eq!(told_whole(&recalled), [&[0][..], &2u64.to_le_bytes(), &text("b")].concat());
        loom_bridge_free(routing);

        let sound = [&speaker[..], &one, &0u64.to_le_bytes(), &960u64.to_le_bytes()].concat();
        assert_eq!(told_whole(&event(call, 5, &[&stream])), [&[3][..], &stream, &sound].concat());

        let word = Word { text: "hi".into(), start: 0.0, end: 0.0, join: false };
        let said = event(call, 9, &[&stream, &encode_events(&[Event::Commit(vec![word])]).expect("the event")]);
        let caption = [&1i64.to_le_bytes()[..], &speaker, &[0], &text("hi")].concat();
        assert_eq!(told_whole(&said), [&[12][..], &one, &caption].concat());

        assert!(loom_bridge_free(call));
        assert_eq!(told(&said), None);
        assert_eq!(told(&event(call, 11, &[])), None);
    }

    #[test]
    fn what_was_heard_of_the_language_is_read_whole() {
        let call = open_routing(1, &[&[1, 2, 0][..], &text("")].concat()).id;
        let (none, one, speaker) = (0u32.to_le_bytes(), 1u32.to_le_bytes(), 7u32.to_le_bytes());
        told(&event(call, 0, &[&text("a"), &none, &one, &text("en"), &none]));
        let orders = told(&event(call, 1, &[&speaker, &8000u32.to_le_bytes(), &[1]])).expect("orders");
        let (request, second) = (2u64.to_le_bytes(), 1f64.to_le_bytes());
        let sound = [&speaker[..], &one, &0u64.to_le_bytes(), &8000u64.to_le_bytes()].concat();
        let identify = [&[8][..], &request, &second, &sound].concat();
        assert!(orders.windows(identify.len()).any(|part| part == identify));

        let routing = open_routing(0, &[&one[..], &text("a"), &one, &text("en"), &none, &none].concat()).id;
        let shares = [&one[..], &text("en"), &0.95f32.to_le_bytes()].concat();
        let known = [&request[..], &[0], &text(""), &routing.to_le_bytes(), &[1], &second, &shares].concat();
        assert_eq!(told_whole(&event(call, 3, &[&known])), [&[7][..], &speaker, &text("en")].concat());
        loom_bridge_free(routing);
        loom_bridge_free(call);
    }
}
