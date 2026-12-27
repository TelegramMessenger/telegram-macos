use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_screen_updates::{
    Build, Error, File, Index, Manifest, SignedFile, Sources, SourcesKind, SourcesManifest, Update,
    signed_content,
};

loom_bridge::border! {
    answer telegram_screen_updates_signed = signed;
    answer telegram_screen_updates_index = index;
    answer telegram_screen_updates_manifest = manifest;
    answer telegram_screen_updates_sources = sources;
}

const READ: u8 = 0;
const REFUSED: u8 = 1;

struct Answer(Vec<u8>);

impl Answer {
    fn number(&mut self, number: i64) {
        self.0.extend_from_slice(&number.to_le_bytes());
    }

    fn count(&mut self, count: usize) {
        self.number(i64::try_from(count).unwrap_or(i64::MAX));
    }

    fn flag(&mut self, flag: bool) {
        self.0.push(flag.into());
    }

    fn text(&mut self, text: &str) {
        self.count(text.len());
        self.0.extend_from_slice(text.as_bytes());
    }

    fn texts<const COUNT: usize>(&mut self, texts: [&str; COUNT]) {
        texts.into_iter().for_each(|text| self.text(text));
    }

    fn optional<T>(&mut self, value: Option<&T>, write: impl FnOnce(&mut Self, &T)) {
        self.flag(value.is_some());
        if let Some(value) = value {
            write(self, value);
        }
    }

    fn list<T>(&mut self, values: &[T], write: impl Fn(&mut Self, &T)) {
        self.count(values.len());
        for value in values {
            write(self, value);
        }
    }

    fn signed_file(&mut self, file: &SignedFile) {
        self.number(file.message.into());
        self.count(file.size);
        self.text(&file.sha256);
        self.0.extend_from_slice(&file.signature);
    }

    fn sources(&mut self, sources: &Sources) {
        self.signed_file(&sources.file);
        self.number(sources.revision);
    }

    fn update(&mut self, update: &Update) {
        self.signed_file(&update.file);
        self.number(update.revision);
        self.flag(update.is_revert);
        self.optional(update.sources.as_ref(), Self::sources);
    }

    fn build(&mut self, build: &Build) {
        self.texts([&build.flavour, &build.app_build, &build.abi]);
        self.optional(build.update.as_ref(), Self::update);
        self.optional(build.baseline.as_ref(), Self::signed_file);
    }

    fn file(&mut self, file: &File) {
        self.text(&file.id);
        self.text(&file.sha256);
        self.count(file.size);
        self.flag(file.is_added);
    }
}

fn answer<T>(
    capacity: usize,
    read: impl FnOnce() -> Result<T, Error>,
    write: impl FnOnce(&mut Answer, T),
) -> LoomBridgeAnswer {
    bytes(|| {
        Some(match read() {
            Ok(value) => {
                let mut answer = Answer(Vec::with_capacity(capacity));
                answer.0.push(READ);
                write(&mut answer, value);
                answer.0
            }
            Err(error) => [&[REFUSED], error.to_string().as_bytes()].concat(),
        })
    })
}

fn split(size: u64, input: &[u8]) -> Option<(&[u8], Option<&str>)> {
    let (document, rest) = input.split_at_checked(usize::try_from(size).ok()?)?;
    let flavour = match rest {
        [] => None,
        [0, flavour @ ..] => Some(str::from_utf8(flavour).ok()?),
        _ => return None,
    };
    Some((document, flavour))
}

pub fn signed(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(
        73,
        || signed_content(input),
        |answer, (content, signature)| {
            answer.count(content.len());
            answer.0.extend_from_slice(&signature);
        },
    )
}

pub fn index(size: u64, input: &[u8]) -> LoomBridgeAnswer {
    let Some((document, flavour)) = split(size, input) else {
        return bytes(|| None);
    };
    answer(
        document.len(),
        || Index::parse(document, |_, _| true, flavour),
        |answer, index| {
            answer.number(index.sequence);
            answer.list(&index.builds, Answer::build);
        },
    )
}

pub fn manifest(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(
        input.len(),
        || Manifest::parse(input),
        |answer, manifest| {
            answer.texts([&manifest.flavour, &manifest.app_build, &manifest.abi]);
            answer.number(manifest.revision);
            answer.list(&manifest.files, Answer::file);
            answer.count(manifest.strings.len());
            for (key, text) in &manifest.strings {
                answer.texts([key, text]);
            }
            answer.list(&manifest.skins, Answer::file);
        },
    )
}

pub fn sources(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    answer(
        input.len(),
        || SourcesManifest::parse(input),
        |answer, manifest| {
            answer.flag(manifest.kind == SourcesKind::Revision);
            answer.texts([&manifest.flavour, &manifest.app_build, &manifest.abi]);
            answer.number(manifest.revision);
            answer.text(&manifest.commit);
            answer.list(&manifest.files, Answer::file);
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_screen_updates::{MAX_INDEX, MAX_MANIFEST};

    const SHA: &str = "ABCDEFabcdef0123456789ABCDEFabcdef0123456789ABCDEFabcdef01234567";
    const SIGNATURE: &str =
        "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QA==";

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        Some((*loom_bridge::find::<Vec<u8>>(id)?).clone())
    }

    fn error_of(answer: LoomBridgeAnswer) -> String {
        let answer = bytes_of(answer).unwrap();
        assert_eq!(answer[0], REFUSED);
        String::from_utf8(answer[1..].to_vec()).unwrap()
    }

    fn document(content: &str) -> Vec<u8> {
        let size = content.len();
        format!("{content}<!-- telegram-loom-signature:\nedSignature: {SIGNATURE}\nlength: {size}\n-->\n")
            .into_bytes()
    }

    fn with_flavour(document: &[u8], flavour: &str) -> Vec<u8> {
        [document, &[0], flavour.as_bytes()].concat()
    }

    fn index_content() -> String {
        let file = |message: u32| {
            format!(r#""message":{message},"size":9,"sha256":"{SHA}","signature":"{SIGNATURE}""#)
        };
        let (update, sources, baseline) = (file(7), file(8), file(9));
        format!(
            r#"{{"format":"telegram-loom-index-v1","flavour":"beta","sequence":5,"builds":[
            {{"flavour":"beta","appBuild":"1","abi":"a","update":{{{update},"revision":3,
            "sources":{{{sources},"revision":3}}}},"baseline":{{{baseline}}}}},
            {{"flavour":"beta","appBuild":"2","abi":"b","update":{{{update},"revision":4,"revert":true}}}},
            {{"flavour":"beta","appBuild":"3","abi":"c"}}]}}"#
        )
    }

    fn manifest_content() -> String {
        format!(
            r#"{{"format":"telegram-loom-update-v1","flavour":"beta","appBuild":"1","abi":"a","revision":3,
            "files":[{{"id":"chat.row","sha256":"{SHA}","size":12,"added":true}},
            {{"id":"chat.info","sha256":"{SHA}","size":2097152}}],
            "skins":[{{"id":"night","sha256":"{SHA}","size":13,"added":true}}],
            "strings":{{"b":"\u0000é","a":""}}}}"#
        )
    }

    fn sources_content(kind: &str) -> String {
        format!(
            r#"{{"format":"telegram-loom-sources-v1","kind":"{kind}","flavour":"beta","appBuild":"1","abi":"a",
            "revision":3,"commit":"{SHA}","files":[{{"id":"chat.row","sha256":"{SHA}","size":12,"added":true}}]}}"#
        )
    }

    fn expected(write: impl FnOnce(&mut Answer)) -> Option<Vec<u8>> {
        let mut answer = Answer(vec![READ]);
        write(&mut answer);
        Some(answer.0)
    }

    fn write_signed(answer: &mut Answer, message: i64) {
        answer.number(message);
        answer.number(9);
        answer.text(&SHA.to_lowercase());
        answer.0.extend(1..=64);
    }

    #[test]
    fn the_index_comes_back_with_every_field() {
        let content = index_content();
        let document = document(&content);
        let parts = expected(|answer| {
            answer.count(content.len());
            answer.0.extend(1..=64);
        });
        assert_eq!(bytes_of(signed(0, &document)), parts);
        let whole = expected(|answer| {
            answer.number(5);
            answer.number(3);
            answer.texts(["beta", "1", "a"]);
            answer.flag(true);
            write_signed(answer, 7);
            answer.number(3);
            answer.flag(false);
            answer.flag(true);
            write_signed(answer, 8);
            answer.number(3);
            answer.flag(true);
            write_signed(answer, 9);
            answer.texts(["beta", "2", "b"]);
            answer.flag(true);
            write_signed(answer, 7);
            answer.number(4);
            answer.flag(true);
            answer.flag(false);
            answer.flag(false);
            answer.texts(["beta", "3", "c"]);
            answer.flag(false);
            answer.flag(false);
        });
        let size = document.len() as u64;
        assert_eq!(bytes_of(index(size, &document)), whole);
        assert_eq!(
            bytes_of(index(size, &with_flavour(&document, "beta"))),
            whole
        );
        let other = error_of(index(size, &with_flavour(&document, "stable")));
        assert_eq!(other, "the index is beta's, not stable's");
        let empty = error_of(index(size, &with_flavour(&document, "")));
        assert_eq!(empty, "the index is beta's, not 's");
    }

    #[test]
    fn the_manifests_come_back_with_every_field() {
        let whole = expected(|answer| {
            answer.texts(["beta", "1", "a"]);
            answer.number(3);
            answer.number(2);
            for (id, size, is_added) in [("chat.row", 12, true), ("chat.info", 2_097_152, false)] {
                answer.text(id);
                answer.text(&SHA.to_lowercase());
                answer.number(size);
                answer.flag(is_added);
            }
            answer.number(2);
            answer.texts(["a", "", "b", "\0é"]);
            answer.number(1);
            answer.text("night");
            answer.text(&SHA.to_lowercase());
            answer.number(13);
            answer.flag(false);
        });
        assert_eq!(bytes_of(manifest(0, manifest_content().as_bytes())), whole);
        for (kind, is_revision) in [("revision", true), ("baseline", false)] {
            let whole = expected(|answer| {
                answer.flag(is_revision);
                answer.texts(["beta", "1", "a"]);
                answer.number(if is_revision { 3 } else { 0 });
                answer.text(&SHA[..40]);
                answer.number(1);
                answer.text("chat.row");
                answer.text(&SHA.to_lowercase());
                answer.number(12);
                answer.flag(false);
            });
            assert_eq!(
                bytes_of(sources(0, sources_content(kind).as_bytes())),
                whole
            );
        }
    }

    #[test]
    fn refusals_keep_their_text() {
        assert_eq!(error_of(signed(0, b"")), "the index is not signed");
        assert_eq!(error_of(signed(0, b"{}\0\xFF")), "the index is not signed");
        let mut short = document("{}");
        short.pop();
        assert_eq!(
            error_of(signed(0, &short)),
            "the index signature is malformed"
        );
        let too_large = vec![b' '; MAX_INDEX + 1];
        assert_eq!(
            error_of(signed(0, &too_large)),
            "the index is over 1048576 bytes"
        );
        assert_eq!(
            error_of(index(too_large.len() as u64, &too_large)),
            "the index is over 1048576 bytes"
        );
        let not_json = "not a JSON object of at most 1048576 bytes";
        for read in [manifest, sources] {
            for input in [
                &b""[..],
                b"\0",
                b"[]",
                b"{\"\xFF\":1}",
                b"{\"a\":1}\0",
                b"{",
            ] {
                assert_eq!(error_of(read(0, input)), not_json);
            }
        }
        let filled = |size: usize| {
            let mut input = manifest_content().into_bytes();
            input.resize(size, b' ');
            input
        };
        assert_eq!(
            bytes_of(manifest(0, &filled(MAX_MANIFEST))).unwrap()[0],
            READ
        );
        assert_eq!(error_of(manifest(0, &filled(MAX_MANIFEST + 1))), not_json);
        let nested = |depth: usize| format!("{{\"a\":{}{}}}", "[".repeat(depth), "]".repeat(depth));
        assert_eq!(
            error_of(manifest(0, nested(512).as_bytes())),
            "not a Loom update manifest"
        );
        for depth in [513, 100_000, 500_000] {
            assert_eq!(error_of(manifest(0, nested(depth).as_bytes())), not_json);
        }
        let large = manifest_content().replace("2097152", "2097153");
        assert_eq!(
            error_of(manifest(0, large.as_bytes())),
            "the manifest lists an invalid screen"
        );
        let path = manifest_content().replace("chat.info", "../info");
        assert_eq!(
            error_of(manifest(0, path.as_bytes())),
            "the manifest lists an invalid screen"
        );
        let twice = manifest_content().replace("chat.info", "chat.row");
        assert_eq!(
            error_of(manifest(0, twice.as_bytes())),
            "the manifest lists a screen twice"
        );
        let kind = sources_content("other");
        assert_eq!(
            error_of(sources(0, kind.as_bytes())),
            "not a Loom sources manifest"
        );
    }

    #[test]
    fn broken_envelopes_are_refused_and_damaged_documents_answered() {
        let document = document(&index_content());
        let size = document.len() as u64;
        for size in [size + 1, u64::MAX, i64::MAX as u64] {
            assert!(bytes_of(index(size, &document)).is_none());
        }
        for rest in [&b"\x01beta"[..], b"beta", b"\0\xFF", b"\0\xED\xA0\x80"] {
            assert!(bytes_of(index(size, &[&document, rest].concat())).is_none());
        }
        let manifests = [manifest_content(), sources_content("revision")].map(String::into_bytes);
        for (input, read) in [
            (&document, signed as fn(u64, &[u8]) -> LoomBridgeAnswer),
            (&manifests[0], manifest),
            (&manifests[1], sources),
        ] {
            for end in 0..input.len() {
                assert_eq!(bytes_of(read(0, &input[..end])).unwrap()[0], REFUSED);
                assert_eq!(
                    bytes_of(index(end as u64, &input[..end])).unwrap()[0],
                    REFUSED
                );
            }
            for place in 0..input.len() {
                let mut input = input.clone();
                for byte in [0, 0xFF, b'"', b'9'] {
                    input[place] = byte;
                    assert!(bytes_of(read(0, &input)).is_some());
                    assert!(bytes_of(index(input.len() as u64, &input)).is_some());
                }
            }
        }
    }
}
