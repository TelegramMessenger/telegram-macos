use super::{Command, Event, Key, Record, Store, Update};

impl Store {
    pub fn acknowledge(&mut self, ticket: u64, id: u32) -> Update {
        if id == 0 {
            return self.fail(ticket);
        }
        let Some(key) = self.tickets.remove(&ticket) else { return Update::default() };
        self.take_banner(&key, id);
        let update = self.accept(key, ticket, id);
        self.discard_obsolete_signals();
        update
    }

    fn take_banner(&mut self, owner: &Key, id: u32) {
        if let Some(previous) = self.key(id)
            && previous != owner
        {
            let previous = previous.clone();
            self.drop_delivered(&previous);
        }
        for (_, r) in self.pending.iter_mut().filter(|(key, r)| *key != owner && r.id == id) {
            r.id = 0;
            r.replacement_closed = false;
        }
        self.earlier.retain(|key, records| {
            if key != owner && records.first().is_some_and(|r| r.id == id) {
                records.remove(0);
            }
            !records.is_empty()
        });
    }

    fn accept(&mut self, key: Key, ticket: u64, id: u32) -> Update {
        let current = self.pending.get(&key).copied();
        let pending = current.filter(|r| r.ticket == ticket);
        let removed = self
            .deferred
            .remove(&ticket)
            .or_else(|| pending.filter(|_| !self.delivered.contains_key(&key)).map(|r| r.live_replacement()));
        let mut update = Update::default();
        if let Some(old) = removed
            && old != 0
            && old != id
            && !self.closed_early.contains_key(&old)
            && self.key(old).is_none()
            && !self.pending.values().any(|r| r.ticket != ticket && r.live_replacement() == old)
        {
            update.commands.push(Command::Close(old));
        }
        if let Some(record) = pending {
            self.pending.remove(&key);
            if let Some(earlier) = self.earlier.remove(&key) {
                self.supersede(&earlier, id, &mut update);
            }
            return self.deliver(&key, record, id, update);
        }
        if let Some(records) = self.earlier.get_mut(&key)
            && let Some(i) = records.iter().position(|r| r.ticket == ticket)
        {
            let older: Vec<_> = records.drain(..i).collect();
            records[0].id = id;
            let mut answer = Update::default();
            self.supersede(&older, id, &mut answer);
            return answer;
        }
        let was_closed = self.closed_early.remove(&id).unwrap_or_default() >= ticket;
        self.responses.retain(|r| r.id != id);
        let delivered = self.delivered.get(&key).filter(|r| r.id == id).copied();
        if let Some(replacement) = self.edits.remove(&ticket)
            && replacement.id == id
            && delivered.is_some_and(|r| r.ticket < ticket)
        {
            self.insert_delivered(&key, replacement);
            update.events.push(Event::Delivered(ticket));
            self.release_older_edits(&key, ticket, &mut update);
            return update;
        }
        if let Some(p) = current {
            if p.id != id && delivered.is_none() && !was_closed {
                update.commands.push(Command::Close(id));
            }
            return update;
        }
        if let Some(record) = delivered {
            if record.ticket >= ticket {
                return update;
            }
            self.drop_delivered(&key);
        }
        if !was_closed {
            update.commands.push(Command::Close(id));
        }
        update
    }

    fn release_older_edits(&mut self, key: &Key, before: u64, update: &mut Update) {
        self.edits.retain(|&ticket, _| {
            if ticket < before && self.tickets.get(&ticket) == Some(key) {
                update.superseded.push(ticket);
                false
            } else {
                true
            }
        });
    }

    fn supersede(&mut self, older: &[Record], keeping: u32, update: &mut Update) {
        update.superseded.extend(older.iter().map(|r| r.ticket));
        if let Some(previous) = older.first().map(|r| r.id).filter(|&id| id != 0 && id != keeping) {
            self.responses.retain(|r| r.id != previous);
            if self.closed_early.remove(&previous).is_none() {
                update.commands.push(Command::Close(previous));
            }
        }
    }

    fn deliver(&mut self, key: &Key, mut record: Record, id: u32, mut update: Update) -> Update {
        if record.id != 0 {
            self.release_older_edits(key, record.ticket, &mut update);
        }
        update.events.push(Event::Delivered(record.ticket));
        let closed = self.closed_early.remove(&id).unwrap_or_default() >= record.ticket
            || (record.replacement_closed && record.id == id);
        if let Some(i) = self
            .responses
            .iter()
            .position(|r| r.id == id && record.ticket <= r.through && record.offers(r.response.action()))
        {
            self.drop_delivered(key);
            if !closed {
                update.commands.push(Command::Close(id));
            }
            update.events.push(Event::Response(record.ticket, self.responses.remove(i).response));
        } else if closed {
            self.drop_delivered(key);
        } else {
            record.id = id;
            self.insert_delivered(key, record);
        }
        self.responses.retain(|r| r.id != id);
        update
    }

    pub fn fail(&mut self, ticket: u64) -> Update {
        let Some(key) = self.tickets.remove(&ticket) else { return Update::default() };
        self.edits.remove(&ticket);
        let mut update = Update::default();
        if let Some(id) = self.deferred.remove(&ticket) {
            if !self.closed_early.contains_key(&id) && self.key(id).is_none() {
                update.commands.push(Command::Close(id));
            }
        } else if let Some(pending) = self.pending.get(&key).copied().filter(|r| r.ticket == ticket) {
            self.pending.remove(&key);
            if let Some(previous) = self.earlier.get_mut(&key).and_then(Vec::pop) {
                if previous.id != 0 {
                    update = self.deliver(&key, previous, previous.id, update);
                } else {
                    self.pending.insert(key.clone(), previous);
                }
            } else if pending.live_replacement() != 0 && !self.delivered.contains_key(&key) {
                update.commands.push(Command::Close(pending.id));
            }
        } else if let Some(older) = self.earlier.get_mut(&key) {
            older.retain(|r| r.ticket != ticket);
        }
        if self.earlier.get(&key).is_some_and(Vec::is_empty) {
            self.earlier.remove(&key);
        }
        self.discard_obsolete_signals();
        update
    }
}
