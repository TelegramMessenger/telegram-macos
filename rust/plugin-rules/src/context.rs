use telegram_characters::cluster_end;

pub enum Context<'a> {
    MessageMenu,
    NewMessage,
    Chat,
    Panel { message: bool, payload: bool },
    Input(&'a str),
    Page { payload: bool },
    Widget,
    Overlay { screen: bool, payload: bool },
    Event { message: bool, new_message: bool, batch: usize, authorized: bool },
    Link(&'a str),
    Command(&'a str),
    Other,
}

#[derive(Default, Debug, PartialEq)]
pub struct Fields<'a> {
    pub peer: bool,
    pub message: bool,
    pub payload: bool,
    pub event: bool,
    pub batch_count: usize,
    pub screen: bool,
    pub text: Option<&'a str>,
}

impl<'a> Context<'a> {
    pub fn fields(&self, has_peer: bool, chats: bool, messages: bool) -> Fields<'a> {
        let mut fields = Fields {
            peer: has_peer && (chats || messages) && !matches!(self, Self::Link(_) | Self::Other),
            ..Fields::default()
        };
        match *self {
            Self::MessageMenu => fields.message = messages,
            Self::NewMessage => {
                fields.message = messages;
                fields.batch_count = usize::from(messages);
            }
            Self::Panel { message, payload } => {
                fields.message = message && messages;
                fields.payload = payload;
            }
            Self::Page { payload } => fields.payload = payload,
            Self::Overlay { screen, payload } => {
                fields.screen = screen;
                fields.payload = payload && messages;
            }
            Self::Event { message, new_message, batch, authorized } => {
                fields.message = message && messages;
                fields.event = authorized;
                if new_message && authorized {
                    fields.batch_count = batch.clamp(1, 16);
                }
            }
            Self::Input(text) => {
                let mut end = text.len().min(256);
                while !text.is_char_boundary(end) {
                    end -= 1;
                }
                fields.text = Some(&text[..end]);
            }
            Self::Link(text) | Self::Command(text) => {
                let mut end = 0;
                for _ in 0..1024 {
                    if end == text.len() {
                        break;
                    }
                    end = cluster_end(text, end);
                }
                fields.text = Some(&text[..end]);
            }
            Self::Chat | Self::Widget | Self::Other => {}
        }
        fields
    }
}
