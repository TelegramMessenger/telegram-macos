use std::str::Split;

use speech::{CaptionSelection, Route, Routing, Verdict};
use telegram_speech_routing as speech;

type Words<'a> = Split<'a, char>;

fn text<'a>(words: &mut Words<'a>) -> Option<&'a str> {
    let word = words.next()?;
    Some(if word == "~" { "" } else { word })
}

fn count(words: &mut Words) -> Option<usize> {
    words.next()?.parse().ok()
}

fn list<'a>(words: &mut Words<'a>) -> Option<Vec<&'a str>> {
    (0..count(words)?).map(|_| text(words)).collect()
}

fn flag(words: &mut Words) -> Option<bool> {
    Some(words.next()? == "1")
}

fn single(words: &mut Words) -> Option<f32> {
    Some(f32::from_bits(u32::from_str_radix(words.next()?, 16).ok()?))
}

fn double(words: &mut Words) -> Option<f64> {
    Some(f64::from_bits(u64::from_str_radix(words.next()?, 16).ok()?))
}

fn maybe(words: &mut Words) -> Option<Option<f64>> {
    let word = words.next()?;
    if word == "~" {
        return Some(None);
    }
    Some(Some(f64::from_bits(u64::from_str_radix(word, 16).ok()?)))
}

fn probabilities<'a>(words: &mut Words<'a>) -> Option<Vec<(&'a str, f32)>> {
    (0..count(words)?).map(|_| Some((text(words)?, single(words)?))).collect()
}

fn joined<T: AsRef<str>>(list: &[T]) -> String {
    list.iter().map(AsRef::as_ref).collect::<Vec<_>>().join(",")
}

fn shown(route: Option<&Route>) -> String {
    route.map_or_else(
        || "-".into(),
        |route| {
            let variants: Vec<String> = route.variants.iter().map(|(a, b)| format!("{a}={b}")).collect();
            let mut variants = variants;
            variants.sort();
            format!("{}|{}|{}|{}", route.key, joined(&route.candidates), joined(&route.languages), joined(&variants))
        },
    )
}

fn routing(words: &mut Words) -> Option<String> {
    let groups = (0..count(words)?)
        .map(|_| Some((text(words)?.to_owned(), list(words)?.into_iter().map(str::to_owned).collect())))
        .collect::<Option<_>>()?;
    let installed = list(words)?.into_iter().map(str::to_owned).collect();
    let variants =
        (0..count(words)?).map(|_| Some((text(words)?.to_owned(), text(words)?.to_owned()))).collect::<Option<_>>()?;
    let routing = Routing::new(groups, installed, variants)?;
    let mut current = routing.starting(&[], true).unwrap_or(Route {
        key: String::new(),
        candidates: Vec::new(),
        languages: Vec::new(),
        variants: Vec::new(),
    });
    let mut captions = CaptionSelection::default();
    let mut out = shown(Some(&current));
    while let Some(kind) = words.next() {
        let route = match kind {
            "s" => {
                let fallback = flag(words)?;
                routing.starting(&list(words)?, fallback)
            }
            "c" => routing.caption_route(text(words)?),
            "a" => routing.starting_captions(&list(words)?),
            "f" => {
                let language = text(words)?;
                routing.route_for(language, &current, flag(words)?)
            }
            "q" => {
                let live = flag(words)?;
                routing.route_among(&probabilities(words)?, &current, live)
            }
            "k" => {
                let remembered = words.next()?;
                let speech_seconds = double(words)?;
                let probabilities = probabilities(words)?;
                let sure = flag(words)?;
                let verdict = Verdict { probabilities: &probabilities, speech_seconds };
                let remembered = (remembered != "~").then_some(remembered);
                captions.route(verdict, remembered, &current, &routing, sure)
            }
            _ => return None,
        };
        out += &format!(";{}", shown(route.as_ref()));
        if let Some(route) = route {
            current = route;
        }
    }
    Some(out)
}

pub fn answer(line: &str) -> Option<String> {
    let mut words = line.split(' ');
    let out = match words.next()? {
        "R" => return routing(&mut words),
        "V" => {
            let minimum = words.next()?;
            let minimum =
                if minimum == "~" { None } else { Some(f32::from_bits(u32::from_str_radix(minimum, 16).ok()?)) };
            let previous = words.next()?;
            let speech_seconds = double(&mut words)?;
            let probabilities = probabilities(&mut words)?;
            let verdict = Verdict { probabilities: &probabilities, speech_seconds };
            let previous = (previous != "~").then_some(previous);
            verdict.language(minimum, previous).unwrap_or("-").to_owned()
        }
        "L" => {
            let codes = list(&mut words)?;
            let one = codes.iter().map(|code| speech::language_code(code).unwrap_or_else(|| "-".into()));
            let all = speech::labels(&codes).map_or_else(|| "-".into(), |labels| joined(&labels));
            format!("{};{all}", one.collect::<Vec<_>>().join(","))
        }
        "O" => {
            let language = text(&mut words)?;
            let script = text(&mut words)?;
            let codes = list(&mut words)?;
            let variants = pairs(&mut words)?;
            let ordered = speech::ordered(language, &codes, script);
            let resolved = speech::resolve(&[language], &codes, &variants, |_| script.to_owned());
            format!("{};{}", joined(&ordered), joined(&resolved))
        }
        "P" => {
            let samples: Vec<f32> = (0..count(&mut words)?).map(|_| single(&mut words)).collect::<Option<_>>()?;
            let kept = speech::speech_only(&samples)?;
            let hash = kept.iter().fold(0xcbf2_9ce4_8422_2325_u64, |hash, sample| {
                (hash ^ u64::from(sample.to_bits())).wrapping_mul(0x0100_0000_01b3)
            });
            format!("{} {hash:x}", kept.len())
        }
        "Q" => {
            let pattern = words.next()?;
            let cut = count(&mut words)?;
            let mut samples: Vec<f32> = pattern
                .chars()
                .flat_map(|frame| {
                    let loud = if frame == 'l' { 0.5 } else { 0.001 };
                    (0..480).map(move |at| if at % 2 == 0 { loud } else { -loud })
                })
                .collect();
            samples.truncate(samples.len().saturating_sub(cut));
            let kept = speech::speech_only(&samples)?;
            let hash = kept.iter().fold(0xcbf2_9ce4_8422_2325_u64, |hash, sample| {
                (hash ^ u64::from(sample.to_bits())).wrapping_mul(0x0100_0000_01b3)
            });
            format!("{} {hash:x}", kept.len())
        }
        "D" => {
            let [a, b, c, d, e] =
                [flag(&mut words)?, flag(&mut words)?, flag(&mut words)?, flag(&mut words)?, flag(&mut words)?];
            let download = u8::from(speech::allows_download(a, b, c, d, e));
            let (since, in_process, age) = (maybe(&mut words)?, maybe(&mut words)?, double(&mut words)?);
            let refresh = speech::should_refresh(since, in_process, age, a, b, c);
            format!("{download}{}", u8::from(refresh))
        }
        _ => return None,
    };
    Some(out)
}

fn pairs<'a>(words: &mut Words<'a>) -> Option<Vec<(&'a str, &'a str)>> {
    (0..count(words)?).map(|_| Some((text(words)?, text(words)?))).collect()
}
