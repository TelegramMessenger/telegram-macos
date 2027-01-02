use crate::address::{has_subdomain, web_path};
use crate::{Action, Link, Query, SendGrams, Wallpaper};

#[derive(Default)]
struct Fields(Vec<u8>);

impl Fields {
    fn data(&mut self, value: Option<&[u8]>) {
        let length = value.map_or(u32::MAX, |value| u32::try_from(value.len()).unwrap_or(u32::MAX));
        self.0.extend(length.to_le_bytes());
        self.0.extend(value.filter(|_| length != u32::MAX).unwrap_or_default());
    }

    fn text(&mut self, value: &str) {
        self.data(Some(value.as_bytes()));
    }

    fn maybe_text(&mut self, value: Option<&String>) {
        self.data(value.map(String::as_bytes));
    }

    fn number(&mut self, value: impl Into<i64>) {
        self.data(Some(&value.into().to_le_bytes()));
    }

    fn maybe_number(&mut self, value: Option<impl Into<i64>>) {
        self.data(value.map(|value| value.into().to_le_bytes()).as_ref().map(<[u8; 8]>::as_slice));
    }

    fn action(&mut self, action: Option<&Action>) {
        let Some(action) = action else { return self.data(None) };
        match action {
            Action::Start { parameter, is_automatic } => {
                self.number(0);
                self.text(parameter);
                self.number(*is_automatic);
            }
            Action::Draft(text) => {
                self.number(1);
                self.text(text);
            }
            Action::Source => self.number(2),
            Action::VoiceChat(hash) => {
                self.number(3);
                self.maybe_text(hash.as_ref());
            }
            Action::AttachBot { bot, start, choices } => {
                self.number(4);
                self.text(bot);
                self.maybe_text(start.as_ref());
                self.maybe_text(choices.as_ref());
            }
            Action::WebApp { app, command } => {
                self.number(5);
                self.text(app);
                self.maybe_text(command.as_ref());
            }
            Action::Album { number, is_gifts } => {
                self.number(6);
                self.number(*number);
                self.number(*is_gifts);
            }
            Action::OpenMedia(second) => {
                self.number(7);
                self.number(*second);
            }
            Action::PollOption(option) => {
                self.number(8);
                self.data(Some(option));
            }
            Action::Direct => self.number(9),
        }
    }

    fn wallpaper(&mut self, wallpaper: &Wallpaper) {
        self.maybe_text(wallpaper.slug.as_ref());
        self.number(wallpaper.has_settings);
        self.number(wallpaper.is_blurred);
        self.maybe_number(wallpaper.intensity);
        self.maybe_number(wallpaper.rotation);
        for color in &wallpaper.colors {
            self.number(*color);
        }
    }

    fn send_grams(&mut self, link: &SendGrams) {
        let (kind, recipient, amount) = match link {
            SendGrams::Wallet => (0, "", None),
            SendGrams::Staking => (1, "", None),
            SendGrams::Invalid => (2, "", None),
            SendGrams::ToName(name, amount) => (3, name.as_str(), *amount),
            SendGrams::ToAddress(address, amount) => (4, address.as_str(), *amount),
        };
        self.number(kind);
        self.text(recipient);
        self.maybe_number(amount);
    }

    fn settings(&mut self, section: &crate::Settings) {
        use crate::Settings::*;
        match section {
            Page(id, focus) => {
                self.text("page");
                self.text(id);
                self.data(focus.map(str::as_bytes));
            }
            Category { name, focus, stories } => {
                self.text("category");
                self.text(name);
                self.text(focus);
                self.number(*stories);
            }
            SelectivePrivacy(rule) => {
                self.text("selectivePrivacy");
                self.text(rule);
            }
            Business(focus) => {
                self.text("business");
                self.text(focus);
            }
            EditProfile(focus) => {
                self.text("editProfile");
                self.text(focus);
            }
            General => self.text("general"),
            Wallpapers => self.text("wallpapers"),
            Devices => self.text("devices"),
            Privacy => self.text("privacy"),
            Passcode => self.text("passcode"),
            TwoStep => self.text("twoStep"),
            TerminateSessions => self.text("terminateSessions"),
            Folders => self.text("folders"),
            NewFolder => self.text("newFolder"),
            Password => self.text("password"),
            LoginEmail => self.text("loginEmail"),
            AutoDelete => self.text("autoDelete"),
            EnableLog => self.text("enableLog"),
            SendGift { stars } => {
                self.text("sendGift");
                self.number(*stars);
            }
            GiftToSelf => self.text("giftToSelf"),
            AskQuestion => self.text("askQuestion"),
            Faq => self.text("faq"),
            PrivacyPolicy => self.text("privacyPolicy"),
            Search => self.text("search"),
            Stars { ton, top_up } => {
                self.text("stars");
                self.number(*ton);
                self.number(*top_up);
            }
            StarStats => self.text("starStats"),
            EarnStars => self.text("earnStars"),
            Premium => self.text("premium"),
            Proxy => self.text("proxy"),
            AddProxy => self.text("addProxy"),
            Calls => self.text("calls"),
            StartCall => self.text("startCall"),
            ChangeNumber => self.text("changeNumber"),
            MyStories => self.text("myStories"),
            MyProfile => self.text("myProfile"),
            QrCode => self.text("qrCode"),
            Chat => self.text("chat"),
        }
    }

    fn link(&mut self, link: &Link) {
        match link {
            Link::Nothing => self.number(0),
            Link::External { confirms } => {
                self.number(1);
                self.number(*confirms);
            }
            Link::Named(named, value) => {
                self.number(2);
                self.number(*named as u8);
                self.text(value);
            }
            Link::Resolved { name, post, opens_profile, action } => {
                self.number(3);
                self.text(name);
                self.maybe_number(*post);
                self.number(*opens_profile);
                self.action(action.as_ref());
            }
            Link::Comments { name, thread, comment } | Link::Topic { name, thread, comment } => {
                self.number(if matches!(link, Link::Comments { .. }) { 4 } else { 5 });
                self.text(name);
                self.number(*thread);
                self.maybe_number(*comment);
            }
            Link::InviteBot { name, start, rights, is_channel } => {
                self.number(6);
                self.text(name);
                self.action(start.as_ref());
                self.maybe_text(rights.as_ref());
                self.number(*is_channel);
            }
            Link::Share { url, text } => {
                self.number(7);
                self.text(url);
                self.maybe_text(text.as_ref());
            }
            Link::Stickers { set, is_emoji } => {
                self.number(8);
                self.number(*is_emoji);
                self.text(set);
            }
            Link::ConfirmPhone { phone, hash } => {
                self.number(9);
                self.text(phone);
                self.text(hash);
            }
            Link::Proxy { address, has_secret } => {
                self.number(10);
                self.number(*has_secret);
                self.text(address);
            }
            Link::LegacyPassport => self.number(11),
            Link::Passport { bot, scope, callback, key, nonce, is_modern } => {
                self.number(12);
                self.number(*bot);
                self.text(scope);
                self.maybe_text(callback.as_ref());
                self.text(key);
                self.text(nonce);
                self.number(*is_modern);
            }
            Link::Wallpaper(wallpaper) => {
                self.number(13);
                self.wallpaper(wallpaper);
            }
            Link::SendGrams(link) => {
                self.number(14);
                self.send_grams(link);
            }
            Link::Settings(section) => {
                self.number(15);
                self.settings(section);
            }
            Link::Premium { referrer } => {
                self.number(16);
                self.maybe_text(referrer.as_ref());
            }
            Link::RestorePurchase => self.number(17),
            Link::Multigift => self.number(18),
            Link::Stars { is_ton } => {
                self.number(19);
                self.number(*is_ton);
            }
            Link::Dictator => self.number(20),
            Link::Story { name, story } => {
                self.number(21);
                self.text(name);
                self.number(*story);
            }
            Link::TopUp { amount, purpose } => {
                self.number(22);
                self.number(*amount);
                self.text(purpose);
            }
            Link::GiftMarket { address } => {
                self.number(23);
                self.text(address);
            }
            Link::CreateBot { manager, bot, title } => {
                self.number(24);
                self.text(manager);
                self.text(bot);
                self.maybe_text(title.as_ref());
            }
            Link::PaidToken { name, token } => {
                self.number(25);
                self.text(name);
                self.text(token);
            }
            Link::Peer { peer, is_group, message, opens_chat } => {
                self.number(26);
                self.number(*peer);
                self.number(*is_group);
                self.maybe_number(*message);
                self.number(*opens_chat);
            }
            Link::BotInvite { name } => {
                self.number(27);
                self.text(name);
            }
            Link::Contact { token, free } => {
                self.number(28);
                self.text(token);
                self.maybe_text(free.as_ref());
            }
        }
    }
}

pub fn encode_link(link: &Link) -> Vec<u8> {
    let mut fields = Fields::default();
    fields.link(link);
    fields.0
}

pub fn encode_address(link: &str) -> Vec<u8> {
    let mut fields = Fields::default();
    fields.text(link);
    fields.number(has_subdomain(link));
    fields.maybe_number(web_path(link).and_then(|length| i64::try_from(length).ok()));
    fields.0
}

pub fn fields(mut input: &[u8]) -> Option<Vec<Option<&str>>> {
    let mut parts = Vec::new();
    while !input.is_empty() {
        let (length, rest) = input.split_first_chunk::<4>()?;
        let length = u32::from_le_bytes(*length);
        let (part, rest) = if length == u32::MAX { (None, rest) } else {
            let (part, rest) = rest.split_at_checked(usize::try_from(length).ok()?)?;
            (Some(std::str::from_utf8(part).ok()?), rest)
        };
        parts.push(part);
        input = rest;
    }
    Some(parts)
}

pub fn encode_query(query: &Query) -> Vec<u8> {
    let mut fields = Fields::default();
    for (name, value) in &query.values {
        fields.text(name);
        fields.text(value);
    }
    for flag in &query.flags {
        fields.text(flag);
        fields.data(None);
    }
    fields.0
}
