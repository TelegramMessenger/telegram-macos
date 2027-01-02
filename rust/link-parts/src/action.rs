use crate::query::Query;
use crate::text::{after, decoded};
use crate::{Link, Options};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    Start { parameter: String, is_automatic: bool },
    Draft(String),
    Source,
    VoiceChat(Option<String>),
    AttachBot { bot: String, start: Option<String>, choices: Option<String> },
    WebApp { app: String, command: Option<String> },
    Album { number: i32, is_gifts: bool },
    OpenMedia(i32),
    PollOption(Vec<u8>),
    Direct,
}

const KEYS: [&str; 12] = [
    "album",
    "collection",
    "startapp",
    "start",
    "startgroup",
    "startchannel",
    "voicechat",
    "videochat",
    "livestream",
    "attach",
    "appname",
    "text",
];

pub(crate) fn draft(value: &str) -> Action {
    let text = if value.contains("://") { value.to_owned() } else { decoded(value) };
    Action::Draft(if after(&text, "@").is_some() { format!(" {text}") } else { text })
}

pub(crate) fn media_action(post: Option<i32>, query: &Query) -> Option<Action> {
    post.filter(|post| *post > 0).and_then(|_| message_action(query))
}

pub(crate) fn message_action(query: &Query) -> Option<Action> {
    query.poll_option().map(Action::PollOption).or_else(|| query.duration().map(Action::OpenMedia))
}

pub(crate) fn chat_action(
    query: &Query,
    name: &str,
    options: Options,
    is_resolve: bool,
) -> Result<Option<Action>, Link> {
    let invite =
        |start, is_channel| Link::InviteBot { name: name.to_owned(), start, rights: query.owned("admin"), is_channel };
    let is_channel = query.has_flag("startchannel");
    let can_invite = options.has_context && (is_resolve || options.has_open_info);
    let invites_by_flag = can_invite && (is_channel || query.has_flag("startgroup"));
    if !is_resolve && invites_by_flag {
        return Err(invite(None, is_channel));
    }
    let mut action = None;
    for (key, value) in KEYS.iter().filter_map(|key| Some((*key, query.get(key)?))) {
        match key {
            "album" | "collection" => {
                let number = crate::text::clamped_number(value);
                action = Some(Action::Album { number, is_gifts: key == "collection" });
            }
            "startapp" if is_resolve => {
                action = Some(Action::WebApp { app: String::new(), command: Some(value.to_owned()) });
            }
            "start" => {
                action = Some(Action::Start { parameter: decoded(value), is_automatic: false });
                break;
            }
            "startgroup" | "startchannel" => {
                if can_invite {
                    let start = Action::Start { parameter: value.to_owned(), is_automatic: !is_resolve };
                    return Err(invite(Some(start), key == "startchannel"));
                }
                if !is_resolve {
                    break;
                }
            }
            "voicechat" | "videochat" | "livestream" => {
                action = Some(Action::VoiceChat(Some(value.to_owned())));
                break;
            }
            "attach" => {
                let (start, choices) = (query.owned("startattach"), Some(value.to_owned()));
                action = Some(Action::AttachBot { bot: value.to_owned(), start, choices });
                break;
            }
            "appname" if is_resolve => {
                action = Some(Action::WebApp { app: value.to_owned(), command: query.owned("startapp") });
                break;
            }
            "text" if action.is_none() && !value.is_empty() => action = Some(draft(value)),
            _ => {}
        }
    }
    if is_resolve && invites_by_flag { Err(invite(None, is_channel)) } else { Ok(action) }
}
