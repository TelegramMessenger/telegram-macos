use std::{
    ffi::c_void,
    sync::{
        Arc, OnceLock,
        atomic::{AtomicPtr, Ordering},
    },
    time::Duration,
};

use mtproto_core::transport::Socks5Auth;
use mtproto_engine_ffi::{MTBytes, MTEngine, MTStreamHost, MTStreamTarget, MTString, mt_engine_set_stream_host, mt_stream_closed, mt_stream_opened, mt_stream_received, mt_stream_sent};

use super::{Datacenter, Door, Failure, Handle, Network, Order, Pace, Proxy, Sink, check, start};
use crate::memory::input;

const LIMIT: Duration = Duration::from_secs(10);

static ENGINE: AtomicPtr<MTEngine> = AtomicPtr::new(std::ptr::null_mut());

struct Attached;

impl Sink for Attached {
    fn opened(&self, stream: u64) {
        unsafe { mt_stream_opened(ENGINE.load(Ordering::Acquire), stream) };
    }

    fn received(&self, stream: u64, bytes: &[u8]) -> bool {
        unsafe { mt_stream_received(ENGINE.load(Ordering::Acquire), stream, MTBytes { data: bytes.as_ptr(), length: bytes.len() }) != 0 }
    }

    fn sent(&self, stream: u64, count: usize) {
        unsafe { mt_stream_sent(ENGINE.load(Ordering::Acquire), stream, count) };
    }

    fn closed(&self, stream: u64, failure: Option<Failure>) {
        let text = failure.map_or("", Failure::name);
        unsafe { mt_stream_closed(ENGINE.load(Ordering::Acquire), stream, MTString { data: text.as_ptr(), length: text.len() }) };
    }
}

fn send(order: Order) {
    static HANDLE: OnceLock<Option<Handle<Order>>> = OnceLock::new();
    match (HANDLE.get_or_init(|| start(Network::system(), Pace::default(), Arc::new(Attached)).ok()), order) {
        (Some(handle), order) => handle.send(order),
        (None, Order::Open { stream, .. } | Order::Carry(stream)) => Attached.closed(stream, Some(Failure::Lost)),
        _ => {}
    }
}

unsafe fn text(data: *const u8, length: usize) -> String {
    String::from_utf8_lossy(unsafe { input(data, length) }).into_owned()
}

unsafe extern "C" fn open(_: *mut c_void, stream: u64, target: *const MTStreamTarget) {
    let target = unsafe { &*target };
    let read = |value: MTString| unsafe { text(value.data, value.length) };
    send(if target.carrier != 0 { Order::Carry(stream) } else { Order::Open { stream, host: read(target.host), port: target.port, name: (target.tls != 0).then(|| read(target.server_name)) } });
}

unsafe extern "C" fn write(_: *mut c_void, stream: u64, bytes: MTBytes) {
    send(Order::Write(stream, unsafe { input(bytes.data, bytes.length) }.to_vec()));
}

unsafe extern "C" fn close(_: *mut c_void, stream: u64) {
    send(Order::Close(stream));
}

unsafe extern "C" fn resume(_: *mut c_void, stream: u64) {
    send(Order::Resume(stream));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_carriers_attach(engine: *mut MTEngine) {
    ENGINE.store(engine, Ordering::Release);
    unsafe { mt_engine_set_stream_host(engine, &MTStreamHost { open: Some(open), write: Some(write), close: Some(close), resume: Some(resume) }) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_web_proxy_set(url: *const u8, length: usize) {
    send(Order::Aim(Door::new(&unsafe { text(url, length) })));
}

#[unsafe(no_mangle)]
pub extern "C" fn pc_web_proxy_want(wanted: bool) {
    send(Order::Want(wanted));
}

#[unsafe(no_mangle)]
pub extern "C" fn pc_web_proxy_renew() {
    send(Order::Renew);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_proxy_check(
    kind: i32, place: *const u8, place_length: usize, port: u16, user: *const u8, user_length: usize, key: *const u8, key_length: usize, datacenter: i16, address: *const u8, address_length: usize,
) -> i32 {
    let (place, user, address, key) = unsafe { (text(place, place_length), text(user, user_length), text(address, address_length), input(key, key_length)) };
    let proxy = match kind {
        0 => {
            let login = (!user.is_empty()).then(|| Socks5Auth { username: user, password: String::from_utf8_lossy(key).into_owned() });
            Some(Proxy::Socks5 { host: place, port, login })
        }
        1 => Some(Proxy::Mtp { host: place, port, secret: key.to_vec() }),
        2 => Door::new(&place).map(|door| Proxy::Web { door, secret: key.to_vec() }),
        _ => None,
    };
    let (Some(proxy), Ok(address)) = (proxy, address.parse()) else { return -(Failure::Name as i32) };
    match check(&Network::system(), &proxy, &Datacenter { id: datacenter, address }, LIMIT) {
        Ok(time) => time.as_millis() as i32,
        Err(failure) => -(failure as i32),
    }
}
