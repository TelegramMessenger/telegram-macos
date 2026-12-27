use super::{ARABIC, CYRILLIC, DEVANAGARI, LATIN};
use std::mem::size_of_val;

#[test]
fn listed_words_and_scores_match_swift() {
    for line in include_str!("../tests/swift.tsv").lines() {
        let (input, answer) = line.split_once('\t').unwrap();
        let mut fields = input.split(' ');
        let group = fields.next().unwrap().parse::<usize>().unwrap();
        let model = [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI][group];
        let words: Vec<_> = fields.collect();
        let (listed, expected) = answer.split_once(' ').unwrap();
        let flags: String = words.iter().map(|word| if model.lists(word) { '1' } else { '0' }).collect();
        assert_eq!(flags, listed, "{input}");
        let scores = model.probabilities(&words);
        assert_eq!(scores.len(), model.languages.len());
        let mut results = expected.split(' ');
        for (code, score) in model.languages.iter().zip(scores) {
            let (language, bits) = results.next().unwrap().split_once('=').unwrap();
            assert_eq!(*code, language);
            let value = f64::from_bits(u64::from_str_radix(bits, 16).unwrap());
            assert!((value - score).abs() <= value * 1e-12, "{input} {code}: {score} vs {value}");
        }
        assert!(results.next().is_none());
    }
}

#[test]
fn a_full_sample_keeps_one_score_per_language() {
    let word = "𐀀".repeat(512);
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        assert!(!model.lists(&word));
        assert_eq!(model.probabilities(&[&word]), vec![0.0; model.languages.len()]);
        assert_eq!(model.probabilities(&["a"; 512]).len(), model.languages.len());
    }
}

#[test]
fn only_observed_pairs_need_their_own_rows() {
    let mut bytes = 0;
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        let n = model.languages.len();
        assert_eq!(&model.pairs[..n], vec![0; n]);
        assert_eq!(model.pairs.len(), (1 + model.rows.iter().filter(|&&row| row != 0).count()) * n);
        bytes += size_of_val(model.keys)
            + size_of_val(model.offsets)
            + size_of_val(model.listings)
            + size_of_val(model.numbers)
            + size_of_val(model.rows)
            + size_of_val(model.pairs)
            + size_of_val(model.openings)
            + size_of_val(model.letters);
    }
    assert!(bytes < 560 * 1024, "{bytes}");
}

#[test]
fn every_spelling_is_in_its_bucket() {
    for model in [&LATIN, &CYRILLIC, &ARABIC, &DEVANAGARI] {
        assert_eq!(model.offsets.first(), Some(&0));
        assert_eq!(usize::from(model.offsets[super::index::BUCKETS]), model.listings.len());
        for (bucket, range) in model.offsets.windows(2).enumerate() {
            for &(start, len, _, _) in &model.listings[usize::from(range[0])..usize::from(range[1])] {
                let key = &model.keys[start as usize..][..len as usize];
                assert_eq!(super::index::bucket(key), bucket, "{key}");
            }
        }
    }
}

#[test]
fn sentences_words_and_groups_match_swift() {
    use super::{Sample, Script, prepare, sentences};

    fn label(script: Script) -> String {
        match script {
            Script::Single(code) => code.to_owned(),
            _ => format!("{script:?}").to_ascii_lowercase(),
        }
    }

    assert!(sentences(" \r\n\t").is_empty());
    assert!(prepare(Sample::Simple("")).words.is_empty());
    for row in include_str!("../tests/prepare.tsv").lines() {
        let fields: Vec<_> = row.split('\t').collect();
        let [text, simple, input, cuts, words, groups] = fields[..] else { panic!("{row}") };
        let parts = sentences(text);
        let lengths = parts.iter().map(|r| r.len().to_string()).collect::<Vec<_>>();
        assert_eq!(lengths.join(","), cuts, "{text}");
        if !parts.is_empty() {
            assert_eq!(parts.into_iter().map(|r| &text[r]).collect::<String>(), text);
        }
        let sample = if simple == "1" { Sample::Simple(input) } else { Sample::NormalizedLowercase(input) };
        let result = prepare(sample);
        let actual = result
            .words
            .iter()
            .map(|w| format!("{}:{}:{}", label(w.script), w.length, &result.text[w.range.clone()]))
            .collect::<Vec<_>>();
        assert_eq!(actual.join(","), words, "{text}");
        let mut grouped = result
            .groups()
            .into_iter()
            .map(|(script, weight, list)| format!("{}:{weight}:{}", label(script), list.join(",")))
            .collect::<Vec<_>>();
        grouped.sort();
        assert_eq!(grouped.join(";"), groups, "{text}");
    }
}
