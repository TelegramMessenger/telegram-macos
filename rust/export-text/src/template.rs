use std::sync::LazyLock;

enum Part {
    Text(String),
    Field(String),
}

macro_rules! file {
    ($name:literal) => {
        include_str!(concat!("../../../packages/ChatExportUI/Sources/ChatExport/Templates/", $name))
    };
}
pub(crate) use file;

macro_rules! templates {
    ($($name:ident $file:literal $keeps_the_last_line:literal)*) => {
        #[derive(Clone, Copy, Debug, Eq, PartialEq)]
        pub enum Template {
            $($name,)*
        }

        impl Template {
            pub const ALL: &[Self] = &[$(Self::$name,)*];
        }

        static PARTS: LazyLock<Vec<Vec<Part>>> = LazyLock::new(|| vec![$(parse(file!($file), $keeps_the_last_line),)*]);
    };
}

templates! {
    ChatHeader "chatHeader.html" true
    ChatFooter "chatFooter.html" false
    Message "message.html" true
    MessagePhoto "messagePhoto.html" true
    MessageInitials "messageInitials.html" true
    Service "service.html" true
    Media "media.html" true
    Overview "overview.html" false
    ChatsPane "chatsPane.html" false
    ImageAttachment "imageAttachment.html" true
    VideoAttachment "videoAttachment.html" true
    Poll "poll.html" true
    Webpage "webpage.html" true
    Pagination "pagination.html" true
    IndexBody "indexBody.html" false
    MenuItem "menuItem.html" true
    Profile "profile.html" false
    ProfileRow "profileRow.html" true
    Entry "entry.html" true
    Dialog "dialog.html" true
    StoryCell "storyCell.html" true
    ThemeStyle "themeStyle.css" false
    ModernStyle "modernStyle.css" false
}

pub(crate) fn load(source: &str, keeps_the_last_line: bool) -> String {
    let mut text = source.replace("\r\n", "\n");
    if !keeps_the_last_line && text.ends_with('\n') {
        text.pop();
    }
    text
}

fn parse(source: &str, keeps_the_last_line: bool) -> Vec<Part> {
    let source = load(source, keeps_the_last_line);
    let mut pieces = source.split("{{");
    let mut parts = vec![Part::Text(pieces.next().unwrap_or_default().into())];
    for piece in pieces {
        let (field, text) = piece.split_once("}}").unwrap_or((piece, ""));
        parts.extend([Part::Field(field.into()), Part::Text(text.into())]);
    }
    parts
}

impl Template {
    pub(crate) fn write(self, out: &mut Vec<u8>, mut write_field: impl FnMut(&str, &mut Vec<u8>)) {
        for part in &PARTS[self as usize] {
            match part {
                Part::Text(text) => out.extend_from_slice(text.as_bytes()),
                Part::Field(name) => write_field(name, out),
            }
        }
    }

    pub fn render(self, fields: &[(&str, &[u8])]) -> Option<Vec<u8>> {
        let mut out = Vec::new();
        let mut is_whole = true;
        self.write(&mut out, |name, out| match fields.iter().find(|field| field.0 == name) {
            Some((_, value)) => out.extend_from_slice(value),
            None => is_whole = false,
        });
        is_whole.then_some(out)
    }
}
