#[cfg(target_os = "android")]
mod android_roots;
mod check;
mod ffi;
mod frames;
mod relay;
mod web;
mod wire;

use std::{collections::HashMap, io, sync::Arc, thread, time::Duration};

pub use check::{Datacenter, Proxy, check};
pub use relay::{Door, Pace};
pub use wire::{Failure, Handle, Network};

use relay::Relay;
use wire::{Event, Wire};

pub trait Sink: Send + Sync {
    fn opened(&self, stream: u64);
    fn received(&self, stream: u64, bytes: &[u8]) -> bool;
    fn sent(&self, stream: u64, count: usize);
    fn closed(&self, stream: u64, failure: Option<Failure>);
}

pub enum Order {
    Open { stream: u64, host: String, port: u16, name: Option<String> },
    Carry(u64),
    Write(u64, Vec<u8>),
    Resume(u64),
    Close(u64),
    Aim(Option<Door>),
    Want(bool),
    Renew,
}

pub fn start(network: Network, pace: Pace, sink: Arc<dyn Sink>) -> io::Result<Handle<Order>> {
    let mut wire = Wire::new(network)?;
    let handle = wire.handle();
    thread::Builder::new().name("carriers".into()).spawn(move || run(&mut wire, &mut Relay::new(sink.clone(), pace), &*sink, pace.connect))?;
    Ok(handle)
}

fn run(wire: &mut Wire<Order>, relay: &mut Relay, sink: &dyn Sink, limit: Duration) {
    let (mut links, mut streams) = (HashMap::<u64, usize>::new(), HashMap::<usize, u64>::new());
    loop {
        for event in wire.wait(relay.due()) {
            let direct = event.link().and_then(|link| streams.get(&link).copied());
            match (event, direct) {
                (Event::Order(Order::Open { stream, host, port, name }), _) => {
                    let link = wire.open(&host, port, name.as_deref(), limit);
                    links.insert(stream, link);
                    streams.insert(link, stream);
                }
                (Event::Order(Order::Carry(stream)), _) => relay.open(wire, stream),
                (Event::Order(Order::Write(stream, bytes)), _) => match links.get(&stream) {
                    Some(link) => wire.write(*link, &bytes),
                    None => relay.write(stream, &bytes),
                },
                (Event::Order(Order::Resume(stream)), _) => match links.get(&stream) {
                    Some(link) => wire.pause(*link, false),
                    None => relay.resume(stream),
                },
                (Event::Order(Order::Close(stream)), _) => match links.remove(&stream) {
                    Some(link) => {
                        streams.remove(&link);
                        wire.close(link);
                    }
                    None => relay.close(wire, stream),
                },
                (Event::Order(Order::Aim(door)), _) => relay.aim(wire, door),
                (Event::Order(Order::Want(wanted)), _) => relay.want(wire, wanted),
                (Event::Order(Order::Renew), _) => relay.renew(wire),
                (Event::Open(_), Some(stream)) => sink.opened(stream),
                (Event::Sent(_, count), Some(stream)) => sink.sent(stream, count),
                (Event::Data(link, bytes), Some(stream)) => wire.pause(link, !sink.received(stream, &bytes)),
                (Event::End(link, failure), Some(stream)) => {
                    streams.remove(&link);
                    links.remove(&stream);
                    sink.closed(stream, failure);
                }
                (event, None) => relay.handle(wire, event),
            }
        }
        relay.tick(wire);
        relay.pump(wire);
    }
}
