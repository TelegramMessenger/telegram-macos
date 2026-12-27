#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Profile {
    Plugin,
    Background,
    Overlay,
}

pub fn profiles(overlay: bool, background: bool, foreground: bool) -> (Profile, Option<Profile>) {
    let main = if background { Profile::Background } else { Profile::Plugin };
    if overlay { (Profile::Overlay, (background || foreground).then_some(main)) } else { (main, None) }
}

pub enum Action<'a> {
    Timer,
    Animate(&'a [Action<'a>]),
    IfElse(&'a [Action<'a>], &'a [Action<'a>]),
    Other,
}

pub fn safe(ops: &[Action<'_>], background: bool) -> bool {
    let mut pending = vec![ops];
    while let Some(block) = pending.pop() {
        if block.len() > 128 {
            return false;
        }
        for op in block {
            match op {
                Action::Timer if background => return false,
                Action::Animate(inner) => pending.push(inner),
                Action::IfElse(yes, no) => pending.extend([*yes, *no]),
                _ => {}
            }
        }
    }
    true
}

#[derive(Default)]
pub struct Declarations {
    pub link: bool,
    pub network: bool,
    pub socket: bool,
    pub bot: bool,
    pub page: bool,
    pub modal: bool,
    pub overlay: bool,
    pub badge: bool,
}

#[derive(Debug, PartialEq)]
pub enum Denial<'a> {
    NotAscii,
    Permission(&'a str),
    Link,
    Write,
    Network,
    Socket,
    Foreground,
    Bot(&'static str),
    Chat,
    Extension(&'static str),
}

pub fn assets(models: bool, audio: bool, grants: &[&str]) -> Result<(), Denial<'static>> {
    if models && !grants.contains(&"assets.3d") {
        Err(Denial::Permission("assets.3d"))
    } else if audio && !grants.contains(&"audio") {
        Err(Denial::Permission("audio"))
    } else {
        Ok(())
    }
}

impl Declarations {
    pub fn authorize<'a>(
        &self,
        name: &str,
        profile: Profile,
        grants: &[&str],
        telegram: impl FnOnce() -> Result<(), Option<&'a str>>,
    ) -> Result<(), Denial<'a>> {
        use Denial::*;
        if !name.is_ascii() || grants.iter().any(|g| !g.is_ascii()) {
            return Err(NotAscii);
        }
        let has = |permission| grants.contains(&permission);
        let fixed = match name {
            "plugin.copyText" => Some("clipboard"),
            "plugin.snapshot" | "plugin.share" => Some("share"),
            "plugin.notify"
            | "plugin.scheduleNotification"
            | "plugin.cancelNotification"
            | "plugin.scheduledNotifications" => Some("notifications"),
            "plugin.authorizeMuteSchedule" => Some("chats.mute.scheduled"),
            _ => None,
        };
        if let Some(permission) = fixed.filter(|&p| !has(p)) {
            return Err(Permission(permission));
        }
        match name {
            "plugin.openURL" if !self.link => Err(Link),
            "plugin.pay" if !self.bot || !has("payments") => Err(Bot("payments")),
            "plugin.currentChat" | "plugin.openChat" if !has("chats.read") && !has("messages.read") => Err(Chat),
            "plugin.openPage" if !self.page || !has("ui.page") => Err(Extension("page")),
            "plugin.openModal" if !self.modal || !has("ui.modal") => Err(Extension("modal")),
            "plugin.overlay" if !self.overlay => Err(Extension("overlay")),
            "plugin.setBadge" if !self.badge => Err(Extension("chatListBadge")),
            _ if name.starts_with("telegram.") => telegram().map_err(|p| p.map_or(Write, Permission)),
            _ if name.starts_with("store.") && !has("store") => Err(Permission("store")),
            _ if name.starts_with("network.") && !self.network => Err(Network),
            _ if name.starts_with("socket.") && !self.socket => Err(Socket),
            _ if name.starts_with("socket.") && profile != Profile::Plugin => Err(Foreground),
            _ if name.starts_with("bot.") && (!self.bot || !has("bot.call")) => Err(Bot("bot.call")),
            _ => Ok(()),
        }
    }
}
