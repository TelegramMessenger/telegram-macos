use loom_mini_app_rules::json::{self, Json};
use loom_mini_app_rules::reply::{self, Event, StorageFailure, StorageKind};
use loom_mini_app_rules::rules::{
    self, BiometryToken, Download, DownloadKind, StorageDecision, StorageOperation, UserGesture,
};
use loom_mini_app_rules::{media, security, text};
use std::io::{self, BufRead, BufWriter, Write};

struct Words<'a>(std::str::SplitAsciiWhitespace<'a>);

impl<'a> Words<'a> {
    fn word(&mut self) -> &'a str {
        self.0.next().unwrap_or("-")
    }

    fn optional(&mut self) -> Option<String> {
        let word = self.word();
        match word {
            "-" => None,
            "." => Some(String::new()),
            _ => {
                let digits = |at: usize| word.get(at..at + 2).and_then(|pair| u8::from_str_radix(pair, 16).ok());
                let bytes: Option<Vec<u8>> = (0..word.len()).step_by(2).map(digits).collect();
                bytes.and_then(|bytes| String::from_utf8(bytes).ok())
            }
        }
    }

    fn string(&mut self) -> String {
        self.optional().unwrap_or_default()
    }

    fn bytes(&mut self) -> Option<Vec<u8>> {
        let word = self.word();
        match word {
            "-" => None,
            "." => Some(Vec::new()),
            _ => {
                let digits = |at: usize| word.get(at..at + 2).and_then(|pair| u8::from_str_radix(pair, 16).ok());
                (0..word.len()).step_by(2).map(digits).collect()
            }
        }
    }

    fn payload(&mut self) -> Option<Json> {
        self.bytes().and_then(|bytes| json::object(&bytes))
    }

    fn flag(&mut self) -> bool {
        self.word() == "1"
    }

    fn integer(&mut self) -> Option<i64> {
        self.word().parse().ok()
    }

    fn double(&mut self) -> f64 {
        f64::from_bits(u64::from_str_radix(self.word(), 16).unwrap_or(0))
    }

    fn list(&mut self) -> Vec<String> {
        let count = self.integer().unwrap_or(0);
        (0..count).map(|_| self.string()).collect()
    }

    fn kind(&mut self) -> StorageKind {
        if self.word() == "device" { StorageKind::Device } else { StorageKind::Secure }
    }

    fn failure(&mut self) -> StorageFailure {
        let word = self.word();
        let all = [
            StorageFailure::Unknown,
            StorageFailure::Quota,
            StorageFailure::Key,
            StorageFailure::Value,
            StorageFailure::StorageNotEmpty,
            StorageFailure::RestoreUnavailable,
            StorageFailure::RestoreCancelled,
        ];
        all.into_iter().find(|failure| failure.raw() == word).unwrap_or(StorageFailure::Unknown)
    }
}

fn hex(value: &str) -> String {
    if value.is_empty() {
        return ".".to_owned();
    }
    value.bytes().map(|byte| format!("{byte:02x}")).collect()
}

fn optional(value: Option<String>) -> String {
    value.map_or_else(|| "none".to_owned(), |value| hex(&value))
}

fn flag(value: bool) -> String {
    u8::from(value).to_string()
}

fn named(event: Event) -> String {
    format!("{} {}", hex(&event.name), hex(&event.data))
}

fn security(kind: &str, words: &mut Words) -> Option<String> {
    Some(match kind {
        "sensitive" => flag(security::is_sensitive(&words.string())),
        "originParts" => {
            let (scheme, host, port) = (words.optional(), words.optional(), words.integer());
            optional(security::origin(scheme.as_deref(), host.as_deref(), port))
        }
        "jsString" => hex(&text::script_string(&words.string())),
        "response" => {
            let (event, data, same, origin) = (words.string(), words.optional(), words.flag(), words.optional());
            optional(security::response_script(&event, data.as_deref(), same, origin.as_deref()))
        }
        "accepts" => {
            let (event, same, main) = (words.string(), words.flag(), words.flag());
            let trusted = words.list();
            let trusted: Vec<&str> = trusted.iter().map(String::as_str).collect();
            let (message, current) = (words.optional(), words.optional());
            flag(security::accepts(&event, same, main, &trusted, message.as_deref(), current.as_deref()))
        }
        "permits" => {
            let (event, same) = (words.string(), words.flag());
            let trusted = words.list();
            let trusted: Vec<&str> = trusted.iter().map(String::as_str).collect();
            flag(security::permits_response(&event, same, &trusted, words.optional().as_deref()))
        }
        "proxy" => {
            hex(if words.word() == "login" { security::LOGIN_PROXY_SOURCE } else { security::EVENT_PROXY_SOURCE })
        }
        _ => return None,
    })
}

fn replies(kind: &str, words: &mut Words) -> Option<Event> {
    Some(match kind {
        "theme" => {
            let count = words.integer().unwrap_or(0);
            let params: Vec<_> = (0..count).map(|_| (words.string(), words.string())).collect();
            let params: Vec<_> = params.iter().map(|(key, value)| (key.as_str(), value.as_str())).collect();
            reply::theme_changed(&params)
        }
        "safeArea" => reply::safe_area_changed(words.double(), words.double(), words.double(), words.double()),
        "contentSafeArea" => {
            reply::content_safe_area_changed(words.double(), words.double(), words.double(), words.double())
        }
        "fullscreen" => reply::fullscreen_changed(words.flag()),
        "popupClosed" => reply::popup_closed(words.optional().as_deref()),
        "biometryInfo" => {
            let (available, kind) = (words.flag(), words.string());
            let (requested, granted, saved) = (words.flag(), words.flag(), words.flag());
            reply::biometry_info(available, &kind, requested, granted, saved, words.optional().as_deref())
        }
        "biometryUpdated" => reply::biometry_token_updated(&words.string()),
        "biometryAuth" => {
            let status = words.string();
            reply::biometry_auth_requested(&status, words.optional().as_deref())
        }
        "fileDownload" => reply::file_download_requested(&words.string()),
        "writeAccess" => reply::write_access_requested(words.flag()),
        "phone" => reply::phone_requested(words.flag()),
        "clipboard" => {
            let id = words.string();
            reply::clipboard_text_received(&id, words.optional().as_deref())
        }
        "saved" => reply::storage_key_saved(words.kind(), &words.string()),
        "received" => {
            let (kind, id, value) = (words.kind(), words.string(), words.optional());
            reply::storage_key_received(kind, &id, value.as_deref(), words.flag())
        }
        "restored" => {
            let id = words.string();
            reply::storage_key_restored(&id, words.optional().as_deref())
        }
        "cleared" => reply::storage_cleared(words.kind(), &words.string()),
        "failed" => reply::storage_failed(words.kind(), &words.string(), words.failure()),
        "customInvoked" => reply::custom_method_invoked(&words.string(), &words.string()),
        "customFailed" => reply::custom_method_failed(&words.string(), &words.string()),
        "invoiceClosed" => reply::invoice_closed(&words.string(), &words.string()),
        "requestedChat" => {
            let id = words.string();
            reply::requested_chat(&id, words.flag())
        }
        "preparedFailed" => reply::prepared_message_failed(words.word()),
        "emojiFailed" => reply::emoji_status_failed(words.word()),
        "emojiAccess" => reply::emoji_status_access_requested(&words.string()),
        _ => return None,
    })
}

fn words(parts: &[String]) -> String {
    parts.join(" ")
}

fn kind_name(kind: DownloadKind) -> &'static str {
    match kind {
        DownloadKind::Photo => "photo",
        DownloadKind::Video => "video",
        DownloadKind::File => "file",
    }
}

fn address<const N: usize>(bytes: Option<[u8; N]>, public: fn([u8; N]) -> bool) -> String {
    bytes.map_or_else(
        || "none".to_owned(),
        |bytes| {
            let digits: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
            format!("{digits} {}", flag(public(bytes)))
        },
    )
}

fn site(link: &str) -> security::Site<'_> {
    let (scheme, rest) = link.split_once("://").map_or((None, link), |(scheme, rest)| (Some(scheme), rest));
    let address = rest.split(['/', '?', '#']).next().unwrap_or_default();
    let (host, port) = match address.rsplit_once(':') {
        Some((host, port)) if port.parse::<i64>().is_ok() => (host, port.parse().ok()),
        _ => (address, None),
    };
    security::Site { scheme, host: Some(host), port }
}

fn addresses(kind: &str, words_in: &mut Words) -> Option<String> {
    let none = || "none".to_owned();
    Some(match kind {
        "media" => flag(media::is_allowed(&words_in.string())),
        "ipv4" => address(media::parse_canonical_ipv4(&words_in.string()), media::is_public_ipv4),
        "ipv6" => address(media::parse_ipv6(&words_in.string()), media::is_public_ipv6),
        "originUrl" => optional(security::origin_of(&words_in.string())),
        "www" => {
            let (launch, target) = (words_in.string(), words_in.string());
            flag(security::is_www_counterpart(site(&launch), site(&target)))
        }
        "tgLink" => {
            let (path, prefix) = (words_in.string(), words_in.string());
            optional(rules::telegram_link(&path, &prefix))
        }
        "openLink" => rules::open_link(words_in.payload().as_ref()).map_or_else(none, |link| {
            format!("{} {} {}", hex(link.url), hex(&link.scheme), flag(link.try_instant_view))
        }),
        "download" => match rules::download_request(words_in.payload().as_ref()) {
            None => none(),
            Some(Download::Reject) => "reject".to_owned(),
            Some(Download::File { url, file_name, kind }) => {
                format!("download {} {} {}", hex(url), hex(&file_name), kind_name(kind))
            }
        },
        "story" => rules::share_to_story(words_in.payload().as_ref()).map_or_else(none, |story| {
            format!("{} {}", hex(story.media_url), story.text.map_or_else(|| "-".to_owned(), hex))
        }),
        _ => return None,
    })
}

fn rules(kind: &str, words_in: &mut Words) -> Option<String> {
    let none = || "none".to_owned();
    Some(match kind {
        "verifyBot" => {
            let bot = words_in.optional();
            flag(rules::is_verify_age_bot(bot.as_deref(), &words_in.string()))
        }
        "verifyAge" => {
            let payload = words_in.payload();
            let minimum = words_in.integer().and_then(|value| i32::try_from(value).ok()).unwrap_or(0);
            rules::verify_age(payload.as_ref(), minimum, words_in.flag()).map_or_else(none, flag)
        }
        "fileName" => optional(rules::sanitize_download_file_name(&words_in.string())),
        "downloadKind" => kind_name(rules::download_kind(&words_in.string())).to_owned(),
        "inline" => {
            let payload = words_in.payload();
            let answer = rules::switch_inline_query(payload.as_ref(), words_in.optional().as_deref());
            answer.map_or_else(none, |inline| {
                let mut parts = vec![hex(&inline.input_text), inline.chat_types.len().to_string()];
                parts.extend(inline.chat_types.iter().map(|kind| hex(kind)));
                words(&parts)
            })
        }
        "sendData" => {
            let data = words_in.optional();
            optional(rules::send_data(data.as_deref(), words_in.flag()))
        }
        "custom" => rules::custom_method(words_in.payload().as_ref())
            .map_or_else(none, |method| words(&[hex(&method.request_id), hex(&method.method), hex(&method.params)])),
        "whitelist" => {
            let id = words_in.integer();
            let values = words_in.bytes().and_then(|bytes| json::parse(&bytes));
            let list = match &values {
                Some(Json::Array(list)) => Some(list.as_slice()),
                _ => None,
            };
            flag(rules::is_whitelisted_bot(id, list))
        }
        "popup" => {
            let payload = words_in.payload();
            rules::popup(payload.as_ref(), &words_in.string()).map_or_else(none, |popup| {
                let mut parts = vec![hex(&popup.title), hex(&popup.message), popup.buttons.len().to_string()];
                for button in &popup.buttons {
                    parts.push(hex(&button.id));
                    parts.push(button.kind.raw().to_owned());
                    parts.push(button.title.as_deref().map_or_else(|| "-".to_owned(), hex));
                }
                words(&parts)
            })
        }
        "biometryToken" => match rules::biometry_token_update(words_in.payload().as_ref()) {
            None => none(),
            Some(BiometryToken::Invalid) => "invalid".to_owned(),
            Some(BiometryToken::Update(token)) => format!("update {}", hex(token)),
        },
        "storage" => {
            words_in.word();
            let operation = match words_in.word() {
                "save" => StorageOperation::Save,
                "get" => StorageOperation::Get,
                "clear" => StorageOperation::Clear,
                _ => StorageOperation::Restore,
            };
            let payload = words_in.payload();
            match rules::storage_request(operation, payload.as_ref(), words_in.flag()) {
                None => none(),
                Some(StorageDecision::Fail { request_id, error }) => {
                    format!("fail {} {}", hex(request_id), error.raw())
                }
                Some(StorageDecision::Save { request_id, key, value }) => {
                    let value = value.map_or_else(|| "-".to_owned(), hex);
                    format!("save {} {} {value}", hex(request_id), hex(key))
                }
                Some(StorageDecision::Get { request_id, key }) => format!("get {} {}", hex(request_id), hex(key)),
                Some(StorageDecision::Clear { request_id }) => format!("clear {}", hex(request_id)),
                Some(StorageDecision::Restore { request_id, key }) => {
                    format!("restore {} {}", hex(request_id), hex(key))
                }
            }
        }
        "emoji" => {
            let payload = words_in.payload();
            let timestamp = words_in.integer().and_then(|value| i32::try_from(value).ok()).unwrap_or(0);
            match rules::parse_emoji_status(payload.as_ref(), timestamp) {
                Ok(status) => {
                    let duration = status.duration.map_or_else(|| "-".to_owned(), |value| value.to_string());
                    format!("ok {} {duration}", status.file_id)
                }
                Err(failure) => format!("fail {}", failure.raw()),
            }
        }
        "gesture" => {
            let recorded = words_in.word();
            let timestamp = u64::from_str_radix(recorded, 16).ok().map(f64::from_bits);
            let now = words_in.double();
            let mut gesture = UserGesture { timestamp };
            let recent = gesture.is_recent(now);
            let consumed = gesture.consume_if_recent(now);
            words(&[flag(recent), flag(consumed), flag(gesture.is_recent(now))])
        }
        "encodeObject" => {
            let object = words_in.payload().unwrap_or_else(|| Json::Object(Vec::new()));
            hex(&reply::encode_object(&object))
        }
        "reject" => {
            let event = words_in.string();
            security::rejection(&event, words_in.payload().as_ref()).map_or_else(none, named)
        }
        "rejectScript" => {
            let (event, payload) = (words_in.string(), words_in.payload());
            let (same, main) = (words_in.flag(), words_in.flag());
            let sender = words_in.optional();
            optional(security::rejection_script(&event, payload.as_ref(), same, main, sender.as_deref()))
        }
        _ => return None,
    })
}

fn answer(line: &str) -> String {
    let mut words = Words(line.split_ascii_whitespace());
    let kind = words.word();
    if kind == "jsonString" {
        return hex(&text::json_string(&words.string()));
    }
    security(kind, &mut words)
        .or_else(|| rules(kind, &mut words))
        .or_else(|| addresses(kind, &mut words))
        .or_else(|| replies(kind, &mut words).map(named))
        .unwrap_or_else(|| "unknown".to_owned())
}

fn main() -> io::Result<()> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(output, "{}", answer(&line?))?;
    }
    Ok(())
}
