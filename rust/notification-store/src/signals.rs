use super::{Command, EarlyResponse, Event, Response, Store, Update};
use telegram_characters::cluster_end;

fn valid_reply(text: &str) -> bool {
    if text.len() > 16_384 {
        return false;
    }
    let mut start = 0;
    while let Some(c) = text[start..].chars().next() {
        if !c.is_whitespace() {
            return true;
        }
        start = cluster_end(text, start);
    }
    false
}

impl Store {
    pub fn closed(&mut self, id: u32) {
        if id == 0 {
            return;
        }
        if let Some(key) =
            self.key(id).cloned().or_else(|| self.pending.iter().find_map(|(k, r)| (r.id == id).then(|| k.clone())))
        {
            self.drop_delivered(&key);
            if let Some(p) = self.pending.get_mut(&key).filter(|r| r.id == id) {
                p.replacement_closed = true;
            }
        } else if !self.tickets.is_empty() {
            self.closed_early.insert(id, self.last_ticket);
        }
    }

    pub fn invoked(&mut self, id: u32, action: &str) -> Update {
        match action {
            "default" => self.respond(id, Response::Opened),
            "dismiss" => self.respond(id, Response::Dismissed),
            _ => Update::default(),
        }
    }

    pub fn replied(&mut self, id: u32, text: &str) -> Update {
        if valid_reply(text) { self.respond(id, Response::Replied(text.into())) } else { Update::default() }
    }

    fn respond(&mut self, id: u32, response: Response) -> Update {
        let action = response.action();
        let mut update = Update::default();
        if let Some(key) = self.key(id) {
            if let Some(record) = self.delivered.get(key).copied().filter(|r| r.offers(action)) {
                self.closed(id);
                update.commands.push(Command::Close(id));
                update.events.push(Event::Response(record.ticket, response));
            }
        } else if id != 0
            && !self.closed_early.contains_key(&id)
            && self.responses.len() < 64
            && !self.responses.iter().any(|r| r.id == id && r.response.action() == action)
            && !self.pending.values().any(|r| r.id == id)
            && self.pending.values().chain(self.earlier.values().flatten()).any(|r| r.offers(action))
        {
            self.responses.push(EarlyResponse { id, through: self.last_ticket, response });
        }
        update
    }

    fn discard_before(&mut self, oldest: u64) {
        self.responses.retain(|r| r.through >= oldest);
        if self.closed_early.len() > self.tickets.len() {
            self.closed_early.retain(|id, through| *through >= oldest || self.deferred.values().any(|v| v == id));
        }
    }

    pub(super) fn discard_obsolete_signals(&mut self) {
        if self.responses.is_empty() && self.closed_early.is_empty() {
            return;
        }
        let oldest = self
            .pending
            .values()
            .chain(self.earlier.values().filter_map(|v| v.first()))
            .map(|r| r.ticket)
            .min()
            .unwrap_or(u64::MAX);
        self.discard_before(oldest);
    }
}
