use crate::{Channel, Effect, File, Machine, Outcome, Refusal, Reply, Timing};

/// The existing synchronous replay and benchmark driver uses the same state
/// machine as the resumable owned production plan.
pub struct Plan<'a> {
    machine: Machine<'a>,
}

impl<'a> Plan<'a> {
    pub fn new(files: &'a [File<'a>], timing: Timing) -> Result<Self, Refusal> {
        Ok(Self { machine: Machine::borrowed(files, timing)? })
    }

    pub fn run(&mut self, channel: &mut impl Channel) -> Result<Outcome<'a>, Refusal> {
        let mut effect = self.machine.begin_legacy_run()?;
        loop {
            for &notice in self.machine.notices() {
                channel.log(self.machine.event(notice).expect("validated notice"));
            }
            let reply = match effect {
                Effect::Scan(from) => Reply::Scanned(channel.scan(from)),
                Effect::Download { .. } => {
                    Reply::Downloaded(channel.download(self.machine.pending_document().expect("pending document")))
                }
                Effect::Send(index) => {
                    let file = self.machine.file(index).expect("validated index");
                    Reply::Sent(channel.send(file.name, file.bytes))
                }
                Effect::Sleep(seconds) => {
                    channel.sleep(seconds);
                    Reply::Slept
                }
                Effect::Done => return self.machine.borrowed_outcome().ok_or(Refusal::InvalidStep),
            };
            effect = self.machine.advance(reply)?;
        }
    }
}
