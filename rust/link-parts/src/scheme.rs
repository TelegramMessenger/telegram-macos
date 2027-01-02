use crate::action::{Action, chat_action, draft, media_action};
use crate::query::Query;
use crate::send_grams::{self, SendGrams};
use crate::text::{after, cut_at, decoded, find, is_found_at, linked_number, linked_peer, until};
use crate::wallpaper::Wallpaper;
use crate::web::{share, thread_link, topic_link};
use crate::{Link, Named, Options, PRIVATE_PEER, SLUG_ROUTES};

const SCHEME: &str = "tg://";
const ROUTES: [&str; 26] = [
    "resolve",
    "msg_url",
    "msg",
    "share",
    "join",
    "addstickers",
    "addemoji",
    "confirmphone",
    "socks",
    "proxy",
    "webproxy",
    "passport",
    "setlanguage",
    "bg",
    "privatepost",
    "settings",
    "premium_offer",
    "restore_purchases",
    "premium_multigift",
    "stars",
    "ton",
    "grams",
    "boost",
    "stars_topup",
    "oauth",
    "newbot",
];
const WHOLE_ROUTES: [&str; 6] = ["msg", "share", "confirmphone", "socks", "proxy", "webproxy"];

pub fn scheme_link(whole: &str, options: Options) -> Option<Link> {
    let rest = whole.strip_prefix(SCHEME)?;
    let command = until(rest, &['?', '/', '#']);
    let is_share = starts_with(rest, "msg_url") || ["msg", "share"].contains(&command);
    let end = if is_share || starts_with(rest, "passport") { rest.len() } else { fragment_start(rest) };
    let (address, action) = (&whole[..SCHEME.len() + end], &rest[..end]);
    let query = Query::read(address, is_share);
    let with_context = |link| if options.has_context { link } else { Link::Nothing };
    let found = match command {
        "user" | "openmessage" if !options.has_open_info => None,
        "user" => query.get("id").and_then(linked_peer).map(|peer| Link::Peer {
            peer,
            is_group: false,
            message: None,
            opens_chat: false,
        }),
        "openmessage" => open_message(&query),
        "companion" | "agent" | "dictator" => Some(with_context(Link::Dictator)),
        "gifts" => Some(with_context(Link::GiftMarket { address: address.to_owned() })),
        _ if after(action, "login").is_some() => query.owned("code").map(|code| Link::Named(Named::LoginCode, code)),
        _ => {
            let Some(name) = route_name(command, action) else {
                let path = find(action, "?").map_or(action, |at| &action[..at]);
                return options.has_context.then(|| Link::Named(Named::UnsupportedScheme, path.to_owned()));
            };
            options.has_context.then(|| route(name, address, action, &query, options)).flatten()
        }
    };
    Some(found.unwrap_or(Link::Nothing))
}

fn starts_with(text: &str, prefix: &str) -> bool {
    text.starts_with(prefix) && is_found_at(text, prefix.len())
}

fn fragment_start(address: &str) -> usize {
    let query = cut_at(address, &['?']).unwrap_or(0);
    cut_at(&address[query..], &['#']).map_or(address.len(), |at| query + at)
}

fn route_name(command: &str, action: &str) -> Option<&'static str> {
    let names = || ROUTES.into_iter().chain([send_grams::PATH]).chain(SLUG_ROUTES.map(|route| route.0));
    names().find(|name| *name == command).or_else(|| {
        names()
            .filter(|name| !WHOLE_ROUTES.contains(name) && after(action, name).is_some())
            .max_by_key(|name| name.len())
    })
}

fn open_message(query: &Query) -> Option<Link> {
    let (peer, is_group) = match (query.get("user_id"), query.get("chat_id")) {
        (Some(user), None) => (user, false),
        (None, Some(group)) => (group, true),
        _ => return None,
    };
    let message = match query.get("message_id") {
        Some(message) => Some(i32::try_from(linked_number(message)?).ok()?),
        None => None,
    };
    Some(Link::Peer { peer: linked_peer(peer)?, is_group, message, opens_chat: true })
}

fn route(name: &str, address: &str, action: &str, query: &Query, options: Options) -> Option<Link> {
    let named = |named, key| Some(Link::Named(named, query.owned(key)?));
    Some(match name {
        "resolve" => return resolve(query, options),
        "msg_url" | "msg" | "share" => return share(query, options),
        "join" => return named(Named::JoinChat, "invite").filter(|_| options.has_open_info),
        "addstickers" | "addemoji" => Link::Stickers { set: query.owned("set")?, is_emoji: name == "addemoji" },
        "confirmphone" => Link::ConfirmPhone { phone: query.owned("phone")?, hash: query.owned("hash")? },
        "socks" | "proxy" => Link::Proxy { address: address.to_owned(), has_secret: name == "proxy" },
        "passport" => return passport(query),
        "setlanguage" => return named(Named::Localization, "lang"),
        "bg" => Link::Wallpaper(Wallpaper::scheme(query)?),
        "privatepost" => return private_post(query, options),
        "settings" => {
            let path = until(action, &['?']);
            let section = if path == "settings" { "" } else { after(path, "settings/")? };
            Link::Settings(crate::settings::destination(section))
        }
        "premium_offer" => Link::Premium { referrer: query.owned("ref") },
        "restore_purchases" => Link::RestorePurchase,
        "premium_multigift" => Link::Multigift,
        "stars" => Link::Stars { is_ton: false },
        "ton" | "grams" => Link::Stars { is_ton: true },
        "boost" => {
            let channel = query.get("channel").map(|channel| format!("{PRIVATE_PEER}{channel}"));
            Link::Named(Named::Boost, channel.or_else(|| query.owned("domain"))?)
        }
        "stars_topup" => Link::TopUp {
            amount: query.get("balance")?.parse().ok()?,
            purpose: query.owned("purpose").unwrap_or_default(),
        },
        "oauth" => return named(Named::OAuth, "token"),
        "newbot" => Link::CreateBot {
            manager: query.filled("manager")?.to_owned(),
            bot: query.owned("username").unwrap_or_default(),
            title: query.owned("name"),
        },
        send_grams::PATH => {
            let is_whole =
                action == name || ["sendgrams?", "sendgrams/"].iter().any(|path| after(action, path).is_some());
            if !is_whole {
                return None;
            }
            let is_staking = send_grams::is_staking(action);
            Link::SendGrams(if is_staking { SendGrams::Staking } else { SendGrams::read(query) })
        }
        _ => return named(SLUG_ROUTES.iter().find(|route| route.0 == name)?.3, "slug"),
    })
}

fn passport(query: &Query) -> Option<Link> {
    let (scope, key) = (decoded(query.get("scope")?), decoded(query.get("public_key")?));
    let is_modern = after(&scope, "{").is_some();
    Some(Link::Passport {
        bot: linked_peer(query.get("bot_id")?)?,
        callback: query.owned("callback_url"),
        key,
        nonce: decoded(query.get(if is_modern { "nonce" } else { "payload" }).unwrap_or("")),
        is_modern,
        scope,
    })
}

fn private_post(query: &Query, options: Options) -> Option<Link> {
    let name = format!("{PRIVATE_PEER}{}", query.get("channel").filter(|_| options.has_open_info)?);
    let post = query.number("post");
    thread_link(&name, post, query).or_else(|| topic_link(&name, query.number("topic"), post, query)).or_else(|| {
        let action = media_action(post, query);
        Some(Link::Resolved { name, post, opens_profile: query.has_flag("profile"), action })
    })
}

fn resolve(query: &Query, options: Options) -> Option<Link> {
    let phone = query.get("phone").map(|phone| {
        let mut phone = phone;
        while let Some(rest) = after(phone, "+") {
            phone = rest;
        }
        phone
    });
    if !options.has_open_info {
        return None;
    }
    if let Some(token) = query.filled("free")
        && let Some(name) = query.get("domain").or(query.get("username")).or(phone)
    {
        return Some(Link::PaidToken { name: name.to_owned(), token: token.to_owned() });
    }
    let opens_profile = query.has_flag("profile");
    let start = || query.owned("startattach");
    let Some(name) = query.get("domain") else {
        let attach = query.owned("attach");
        let action = attach
            .map(|bot| Action::AttachBot { choices: Some(bot.clone()), bot, start: start() })
            .or_else(|| query.filled("text").map(draft));
        return Some(Link::Resolved { name: phone?.to_owned(), post: None, opens_profile, action });
    };
    let mut action = match chat_action(query, name, options, true) {
        Ok(action) => action,
        Err(invite) => return Some(invite),
    };
    if action.is_none() {
        action = if query.has_flag("startapp") {
            Some(Action::WebApp { app: String::new(), command: None })
        } else if query.has_call_flag() {
            Some(Action::VoiceChat(None))
        } else if query.get("startattach").is_some() || query.has_flag("startattach") {
            Some(Action::AttachBot { bot: name.to_owned(), start: start(), choices: query.owned("choose") })
        } else {
            query.has_flag("direct").then_some(Action::Direct)
        };
    }
    match name {
        "telegrampassport" => return Some(Link::LegacyPassport),
        "oauth" => {
            if let Some(token) = query.owned("startapp") {
                return Some(Link::Named(Named::OAuth, token));
            }
        }
        "addtheme" => return Some(Link::Named(Named::Theme, String::new())),
        _ => {}
    }
    if query.has_flag("boost") {
        return Some(Link::Named(Named::Boost, name.to_owned()));
    }
    let (post, topic) = (query.number("post"), query.number("topic"));
    thread_link(name, post, query)
        .or_else(|| {
            Some(Link::Comments {
                name: name.to_owned(),
                thread: topic?,
                comment: Some(query.number("comment").filter(|&id| id > 0)?),
            })
        })
        .or_else(|| topic_link(name, topic, post, query))
        .or_else(|| {
            let story = query.number("story").filter(|&id| id > 0)?;
            Some(Link::Story { name: name.to_owned(), story })
        })
        .or_else(|| {
            let action = action.or_else(|| media_action(post, query));
            Some(Link::Resolved { name: name.to_owned(), post, opens_profile, action })
        })
}
