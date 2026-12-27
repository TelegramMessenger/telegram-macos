use crate::text_fields::{FIELD, LINE, fields};
use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_notification_store::{
    Action, Call, Capabilities, Command, Event, Hint, Key, Reply, Request, Response, Store, Update,
};

border! {
    answer telegram_notification_call = call;
    answer telegram_notification_store_open = open;
    answer telegram_notification_store_copy = copy;
    answer telegram_notification_store_step = step;
}

#[derive(Default)]
struct Lines(Vec<u8>);

impl Lines {
    fn add(&mut self, kind: &str, fields: &[&str]) {
        self.0.extend_from_slice(kind.as_bytes());
        for field in fields {
            self.0.push(FIELD);
            self.0.extend_from_slice(field.as_bytes());
        }
        self.0.push(LINE);
    }

    fn number(&mut self, kind: &str, number: u64) {
        self.add(kind, &[&number.to_string()]);
    }

    fn numbers(&mut self, kind: &str, numbers: Vec<u64>) {
        numbers
            .into_iter()
            .for_each(|number| self.number(kind, number));
    }

    fn update(&mut self, update: Update) {
        for command in update.commands {
            match command {
                Command::Notify { ticket, replaces } => {
                    self.add("notify", &[&ticket.to_string(), &replaces.to_string()]);
                }
                Command::Close(id) => self.number("close", id.into()),
            }
        }
        for event in update.events {
            match event {
                Event::Delivered(ticket) => self.number("delivered", ticket),
                Event::Response(ticket, Response::Opened) => self.number("opened", ticket),
                Event::Response(ticket, Response::Dismissed) => self.number("dismissed", ticket),
                Event::Response(ticket, Response::Replied(text)) => {
                    self.add("replied", &[&ticket.to_string(), &text])
                }
            }
        }
        self.numbers("superseded", update.superseded);
    }
}

fn call(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let [
            title,
            subtitle,
            body,
            sound,
            dismiss,
            reply,
            placeholder,
            submit,
        ] = fields(input)?.try_into().ok()?;
        let has = |bit: u32| flags >> bit & 1 != 0;
        let capabilities = Capabilities {
            actions: has(0),
            body: has(1),
            body_markup: has(2),
            inhibitions: false,
            inline_reply: has(3),
            sound: has(4),
        };
        let reply = match reply {
            Some(title) => Some(Reply {
                title,
                placeholder: placeholder?,
                submit: submit?,
            }),
            None => None,
        };
        let call = Call::new(
            Request {
                title: title?,
                subtitle,
                body: body?,
                sound,
                dismiss,
                reply,
            },
            capabilities,
        );
        let mut lines = Lines::default();
        lines.add("text", &[&call.summary, &call.body]);
        for (action, title) in &call.actions {
            lines.add("action", &[action.name(), title]);
        }
        for (name, hint) in &call.hints {
            match hint {
                Hint::Text(text) => lines.add("hint", &[name, text]),
                Hint::Flag(value) => lines.add("flag", &[name, if *value { "1" } else { "0" }]),
            }
        }
        Some(lines.0)
    })
}

#[derive(Clone, Default)]
struct Kept {
    store: Store,
    held: Vec<(u64, bool)>,
}

impl Kept {
    fn step(&mut self, name: &str, rest: &[Option<&str>]) -> Option<Lines> {
        let number = |i: usize| rest.get(i).copied().flatten()?.parse::<u64>().ok();
        let banner = || number(0).and_then(|id| u32::try_from(id).ok());
        let text = |i: usize| rest.get(i).copied().flatten();
        let mut lines = Lines::default();
        match name {
            "pending" => lines.numbers("ticket", self.store.pending()),
            "delivered" => lines.numbers("ticket", self.store.delivered()),
            "post" => {
                let account = match rest.first()? {
                    Some(account) => Some(account.parse().ok()?),
                    None => None,
                };
                let actions: Vec<_> = rest
                    .get(2..)?
                    .iter()
                    .step_by(2)
                    .map(|name| Action::named((*name)?))
                    .collect::<Option<_>>()?;
                lines.update(self.store.post(Key::new(account, text(1)?), &actions)?);
            }
            "acknowledge" => lines.update(
                self.store
                    .acknowledge(number(0)?, number(1)?.try_into().ok()?),
            ),
            "fail" => lines.update(self.store.fail(number(0)?)),
            "closed" => self.store.closed(banner()?),
            "invoked" => lines.update(self.store.invoked(banner()?, text(1)?)),
            "replied" => lines.update(self.store.replied(banner()?, text(1)?)),
            "server lost" => lines.numbers("ticket", self.store.server_lost()),
            "remove pending" => lines.numbers("ticket", self.store.remove_pending(&names(rest)?)),
            "cancel pending" => {
                let cancelled = self.store.cancel_pending(&names(rest)?);
                lines.numbers("ticket", cancelled.tickets);
                for (ticket, id) in cancelled.banners {
                    lines.add("banner", &[&ticket.to_string(), &id.to_string()]);
                }
            }
            "remove delivered" => lines.update(self.store.remove_delivered(&names(rest)?)),
            _ => return None,
        }
        let held = self.store.held();
        for &(ticket, shown) in &self.held {
            match held.binary_search_by_key(&ticket, |now| now.0) {
                Err(_) => lines.number("released", ticket),
                Ok(i) if shown && !held[i].1 => lines.number("picture", ticket),
                Ok(_) => {}
            }
        }
        self.held = held;
        Some(lines)
    }
}

fn names<'a>(fields: &[Option<&'a str>]) -> Option<Vec<&'a str>> {
    fields.iter().copied().collect()
}

fn store(kept: Kept) -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(kept)))
}

fn open(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    store(Kept::default())
}

fn copy(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    match find::<Mutex<Kept>>(id) {
        Some(kept) => store(kept.lock().unwrap_or_else(PoisonError::into_inner).clone()),
        None => bytes(|| None),
    }
}

fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<Mutex<Kept>>(id)?;
        let fields = fields(input)?;
        let (name, rest) = fields.split_first()?;
        let mut kept = kept.lock().unwrap_or_else(PoisonError::into_inner);
        Some(kept.step((*name)?, rest)?.0)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(kept: &mut Kept, line: &str) -> Option<String> {
        let words: Vec<_> = line
            .split('|')
            .map(|word| (word != "-").then_some(word))
            .collect();
        let lines = kept.step(words[0]?, &words[1..])?.0;
        Some(
            lines
                .split(|b| *b == LINE)
                .map(|line| {
                    line.split(|b| *b == FIELD)
                        .map(|f| std::str::from_utf8(f).unwrap())
                        .collect::<Vec<_>>()
                        .join(" ")
                })
                .collect::<Vec<_>>()
                .join(";"),
        )
    }

    #[test]
    fn a_reply_before_the_number_goes_to_its_own_message() {
        let mut kept = Kept::default();
        for (line, expected) in [
            ("post|7|m1|default||inline-reply|Reply", "notify 1 0;"),
            ("replied|10|Hi", ""),
            ("post|-|m1|default|", "notify 2 0;"),
            ("pending", "ticket 1;ticket 2;"),
            (
                "acknowledge|1|10",
                "close 10;delivered 1;replied 1 Hi;released 1;",
            ),
            ("acknowledge|2|11", "delivered 2;"),
            ("invoked|11|default", "close 11;opened 2;released 2;"),
            ("delivered", ""),
            ("post|-|m1", "notify 3 0;"),
            ("post|-|m1", "notify 4 0;"),
            ("acknowledge|3|12", ""),
            ("closed|12", "picture 3;"),
            ("cancel pending|m1|x", "ticket 4;released 3;released 4;"),
            ("post|1|m2", "notify 5 0;"),
            ("server lost", "ticket 5;released 5;"),
        ] {
            assert_eq!(run(&mut kept, line).as_deref(), Some(expected), "{line}");
        }
    }

    #[test]
    fn broken_steps_change_nothing() {
        let mut kept = Kept::default();
        run(&mut kept, "post|1|m1|default|").unwrap();
        for line in [
            "post",
            "post|x|m1",
            "post|1|-",
            "post|1|m1|unknown|",
            "acknowledge|1",
            "acknowledge|1|4294967296",
            "closed|-",
            "replied|1",
            "remove delivered|-",
            "other",
        ] {
            assert_eq!(run(&mut kept, line), None, "{line}");
        }
        assert_eq!(run(&mut kept, "pending").as_deref(), Some("ticket 1;"));
        assert_eq!(
            run(&mut kept, "acknowledge|1|4294967295").as_deref(),
            Some("delivered 1;")
        );
    }
}
