use crate::action::{Action, chat_action, media_action, message_action};
use crate::query::Query;
use crate::send_grams::{self, SendGrams};
use crate::text::{after, cut_at, find, is_digit, replaced, split, until, without_last_slash};
use crate::wallpaper::Wallpaper;
use crate::{Link, Named, Options, PRIVATE_PEER, SLUG_ROUTES};

const WITHOUT_QUERY: [&str; 6] = ["joinchat", "addstickers", "addemoji", "setlanguage", "boost", "login"];
const PLUS: [&str; 3] = ["+", "%2B", "%2b"];

pub fn web_link(whole: &str, start: usize, options: Options) -> Option<Link> {
    let address = until(whole.get(start..)?, &['#']);
    if let Some(link) = command_link(address, options) {
        return Some(link);
    }
    let query_start = cut_at(address, &['?']);
    let query = query_start.map(|at| Query::read(&address[at..], false)).unwrap_or_default();
    let mut parts: Vec<&str> = split(&address[..query_start.unwrap_or(address.len())], '/').collect();
    if (parts[0] == "share" && (query_start.is_some() || parts.len() > 1)) || parts.starts_with(&["msg", "url"]) {
        return options
            .has_open_info
            .then(|| share(&Query::read(whole, true), options).unwrap_or(Link::External { confirms: false }));
    }
    if parts.len() > 1 && parts.last().is_some_and(|part| part.is_empty()) {
        parts.pop();
    }
    if parts.len() == 1 {
        return name_link(parts[0], &query, options);
    }
    options.has_open_info.then(|| message_link(&parts, &query, options)).flatten()
}

pub(crate) fn share(query: &Query, options: Options) -> Option<Link> {
    let url = query.get("url").or(query.filled("text").map(|_| "")).filter(|_| options.has_context)?;
    Some(Link::Share { url: url.to_owned(), text: query.owned("text") })
}

fn command_link(link: &str, options: Options) -> Option<Link> {
    let mut address = link;
    let command = until(link, &['/']);
    if WITHOUT_QUERY.contains(&command) || SLUG_ROUTES.iter().any(|route| route.1 == command) {
        address = until(link, &['?']);
        address = without_last_slash(address).filter(|shorter| find(shorter, "/").is_some()).unwrap_or(address);
    }
    let has_context = options.has_context;
    if has_context && send_grams::is_staking(address) {
        return Some(Link::SendGrams(SendGrams::Staking));
    }
    if has_context && send_grams::is_web_path(address) {
        return Some(Link::SendGrams(SendGrams::read(&Query::read(address, false))));
    }
    let slash = cut_at(address, &['/']);
    if let Some(slash) = slash
        && let Some((_, _, falls_back, named)) = SLUG_ROUTES.iter().find(|route| route.1 == &address[..slash])
    {
        let slug = &address[slash + 1..];
        return if has_context && find(slug, "/").is_none() {
            Some(Link::Named(*named, slug.to_owned()))
        } else {
            falls_back.then_some(Link::External { confirms: false })
        };
    }
    let named = |named, value: &str| Link::Named(named, value.to_owned());
    if let Some(value) = after(address, "joinchat/") {
        return (options.has_open_info && has_context).then(|| named(Named::JoinChat, value));
    }
    for (prefix, is_emoji) in [("addstickers/", false), ("addemoji/", true)] {
        if let Some(value) = after(address, prefix) {
            return has_context.then(|| Link::Stickers { set: value.to_owned(), is_emoji });
        }
    }
    if let Some(value) = after(address, "setlanguage/") {
        return (has_context && !value.is_empty()).then(|| named(Named::Localization, value));
    }
    if let Some(code) = after(address, "login/").filter(|code| !code.is_empty() && find(code, "/").is_none()) {
        return Some(named(Named::LoginCode, code));
    }
    if let Some(value) = after(address, "bg/") {
        let is_open = has_context && !value.is_empty();
        return Some(if is_open { Link::Wallpaper(Wallpaper::web(value)) } else { Link::External { confirms: false } });
    }
    if let Some(value) = after(address, "newbot/") {
        let mut path = split(until(value, &['?']), '/');
        let manager = path.next().filter(|manager| has_context && !manager.is_empty())?.to_owned();
        let title = Query::read(value, false).get("name").map(|name| replaced(name, '+', " "));
        return Some(Link::CreateBot { manager, bot: path.next().unwrap_or("").to_owned(), title });
    }
    if !has_context {
        return None;
    }
    let path = until(address, &['?']);
    if let Some(token) = after(path, "contact/").and_then(without_last_slash)
        && options.has_open_info
        && !token.is_empty()
        && find(token, "/").is_none()
    {
        let free = Query::read(address, false).filled("free").map(str::to_owned);
        return Some(Link::Contact { token: token.to_owned(), free });
    }
    if without_last_slash(path).unwrap_or(path) == "confirmphone" {
        let query = Query::read(address, false);
        return Some(Link::ConfirmPhone { phone: query.owned("phone")?, hash: query.owned("hash")? });
    }
    if address == "boost" || after(address, "boost/").is_some() || after(address, "boost?").is_some() {
        if let Some(name) = after(address, "boost/") {
            if !name.is_empty() && find(name, "/").is_none() {
                return Some(named(Named::Boost, name));
            }
            if !name.is_empty() {
                return None;
            }
        }
        let query = Query::read(link, false);
        return query.get("c").map(|channel| named(Named::Boost, &format!("{PRIVATE_PEER}{channel}")));
    }
    None
}

fn name_link(name: &str, query: &Query, options: Options) -> Option<Link> {
    let mut action = match chat_action(query, name, options, false) {
        Ok(action) => action,
        Err(invite) => return Some(invite),
    };
    if action.is_none() && query.has_call_flag() {
        action = Some(Action::VoiceChat(None));
    }
    if query.has_flag("startapp") {
        action = Some(Action::WebApp { app: String::new(), command: None });
    }
    if action.is_none() && options.has_source {
        action = Some(Action::Source);
    }
    if !options.has_open_info {
        return None;
    }
    if name == "iv" || name.is_empty() {
        return Some(Link::External { confirms: name.is_empty() });
    }
    if !options.has_context {
        return None;
    }
    if let Some(slug) = ["$", "%24"].iter().find_map(|sign| after(name, sign)) {
        return Some(Link::Named(Named::Invoice, slug.to_owned()));
    }
    let opens_profile = query.has_flag("profile");
    let paid_token = |name: &str| {
        let token = query.filled("free")?.to_owned();
        Some(Link::PaidToken { name: name.to_owned(), token })
    };
    let resolved = |name: &str, action| Link::Resolved { name: name.to_owned(), post: None, opens_profile, action };
    if let Some(phone) = PLUS
        .iter()
        .find_map(|plus| name.strip_prefix(plus))
        .or_else(|| name.strip_prefix("%20").filter(|rest| !rest.is_empty()))
        .filter(|phone| !phone.is_empty() && phone.chars().all(is_digit))
    {
        return paid_token(phone).or_else(|| Some(resolved(phone, action)));
    }
    if let Some(hash) = PLUS.iter().chain(&["%20"]).find_map(|plus| after(name, plus)).filter(|hash| !hash.is_empty()) {
        return Some(Link::Named(Named::JoinChat, hash.to_owned()));
    }
    let start_attach = query.owned("startattach");
    if let Some(command) = query.owned("startapp") {
        action = Some(Action::WebApp { app: String::new(), command: Some(command) });
    } else if query.get("attach").is_none() && (start_attach.is_some() || query.has_flag("startattach")) {
        action = Some(Action::AttachBot { bot: name.to_owned(), start: start_attach, choices: query.owned("choose") });
    } else if query.has_flag("direct") {
        action = Some(Action::Direct);
    }
    if query.has_flag("boost") {
        return Some(Link::Named(Named::Boost, name.to_owned()));
    }
    if let Some(story) = query.number("story").filter(|&id| id > 0) {
        return Some(Link::Story { name: name.to_owned(), story });
    }
    if let Some(thread) = query.number("topic") {
        if let Some(comment) = query.number("comment").filter(|&id| id > 0) {
            return Some(Link::Comments { name: name.to_owned(), thread, comment: Some(comment) });
        }
        return Some(Link::Topic { name: name.to_owned(), thread, comment: None });
    }
    paid_token(name).or_else(|| Some(resolved(name, action)))
}

pub(crate) fn thread_link(name: &str, post: Option<i32>, query: &Query) -> Option<Link> {
    let post = post?;
    let (thread, comment) = match (query.number("comment"), query.number("thread")) {
        (Some(comment), _) => (post, comment),
        (None, Some(thread)) => (thread, post),
        (None, None) => return None,
    };
    Some(Link::Comments { name: name.to_owned(), thread, comment: Some(comment) })
}

pub(crate) fn topic_link(name: &str, thread: Option<i32>, post: Option<i32>, query: &Query) -> Option<Link> {
    let thread = thread?;
    media_action(post, query).is_none().then(|| Link::Topic { name: name.to_owned(), thread, comment: post })
}

fn message_link(parts: &[&str], query: &Query, options: Options) -> Option<Link> {
    let (name, last) = (parts[0], parts[parts.len() - 1]);
    let is_private = name == "c";
    if !is_private && name == "s" {
        return Some(Link::External { confirms: false });
    }
    if !options.has_context {
        return None;
    }
    if name == "addtheme" {
        return Some(Link::Named(Named::Theme, parts[1].to_owned()));
    }
    if is_private {
        let name = format!("{PRIVATE_PEER}{}", parts[1]);
        let post = if parts.len() == 2 { None } else { last.parse().ok() };
        let thread = query.number("topic").or_else(|| if parts.len() == 4 { parts[2].parse().ok() } else { None });
        return Some(
            thread_link(&name, post, query).or_else(|| topic_link(&name, thread, post, query)).unwrap_or_else(|| {
                if query.has_flag("boost") {
                    return Link::Named(Named::Boost, name.clone());
                }
                Link::Resolved { name: name.clone(), post, opens_profile: false, action: message_action(query) }
            }),
        );
    }
    let post = last.parse().ok();
    let mut action = query.duration().map(Action::OpenMedia);
    let command = query.owned("startapp");
    let has_app = (parts.len() == 2 && post.is_none()) || (parts.len() == 3 && command.is_some());
    if query.get("t").is_none() && !parts[1].is_empty() && has_app {
        action = Some(Action::WebApp { app: parts[1].to_owned(), command });
    }
    if let Some(option) = query.poll_option() {
        action = Some(Action::PollOption(option));
    }
    if action.is_none() && options.has_source {
        action = Some(Action::Source);
    }
    let name = name.to_owned();
    if parts.len() == 3
        && let Some(number) = post
    {
        let album = |is_gifts| Link::Resolved {
            name: name.clone(),
            post: None,
            opens_profile: false,
            action: Some(Action::Album { number, is_gifts }),
        };
        match parts[1] {
            "a" => return Some(album(false)),
            "c" => return Some(album(true)),
            "s" => return Some(Link::Story { name, story: number }),
            _ => {}
        }
    }
    let thread = query.number("topic").or_else(|| if parts.len() == 3 { parts[1].parse().ok() } else { None });
    let opens_profile = parts[1..].contains(&"profile");
    thread_link(&name, post, query).or_else(|| topic_link(&name, thread, post, query)).or(Some(Link::Resolved {
        name,
        post,
        opens_profile,
        action,
    }))
}
