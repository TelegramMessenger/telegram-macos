#![cfg(target_os = "linux")]

use std::{
    ffi::c_void,
    sync::{Condvar, Mutex},
    time::{Duration, Instant},
};

use base64::{Engine, engine::general_purpose::STANDARD};
use client_native::{
    MTAddress, MTBytes, MTEvent, MTProxy, MTRequest, MTSaltEntry, MTSessionSetup, MTString, MTWebEndpoint, mt_buffer_free, mt_engine_create, mt_engine_next_request_id, mt_session_create, mt_session_send,
    mt_session_set_transport, mt_session_set_web_endpoint,
};
use mtproto_testserver::{Blackhole, SERVER_SALT, ServerOptions, TestServer, WEB_FRONT_NAME, WebFront, call, random_key};

unsafe extern "C" {
    fn pc_carriers_attach(engine: *mut c_void);
    fn pc_proxy_check(
        kind: i32, place: *const u8, place_length: usize, port: u16, user: *const u8, user_length: usize, key: *const u8, key_length: usize, datacenter: i16, address: *const u8, address_length: usize,
    ) -> i32;
}

#[derive(Default)]
struct Done {
    ids: Mutex<Vec<u64>>,
    news: Condvar,
}

unsafe extern "C" fn heard(done: *mut c_void, _: u64, event: *const MTEvent) {
    let (done, event) = unsafe { (&*(done as *const Done), &*event) };
    if !event.payload.is_null() {
        unsafe { mt_buffer_free(event.payload) };
    }
    if event.kind == 1 {
        done.ids.lock().unwrap().push(event.request_id);
        done.news.notify_all();
    }
}

fn text(text: &str) -> MTString {
    MTString { data: text.as_ptr(), length: text.len() }
}

fn bytes(bytes: &[u8]) -> MTBytes {
    MTBytes { data: bytes.as_ptr(), length: bytes.len() }
}

fn asks(engine: *mut client_native::MTEngine, done: &Done, front: &str, port: u16) -> bool {
    let (key, silent) = (random_key(9), Blackhole::start());
    let (host, port_of_silent) = (silent.address.ip().to_string(), silent.address.port());
    let address = MTAddress { host: text(&host), port: port_of_silent, secret: bytes(&[]) };
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs_f64();
    let salt = MTSaltEntry { salt: SERVER_SALT, valid_since: now - 60., valid_until: now + 3600. };
    let mut setup: MTSessionSetup = unsafe { std::mem::zeroed() };
    (setup.datacenter_id, setup.obfuscation_dc_id, setup.addresses, setup.address_count) = (2, 2, &address, 1);
    setup.proxy = MTProxy { kind: 0, host: text(""), port: 0, username: text(""), password: text(""), secret: bytes(&[]) };
    (setup.auth_key, setup.salts, setup.salt_count, setup.keep_connected, setup.request_timeout) = (bytes(key.bytes()), &salt, 1, 1, 5.);
    let body = call(1, b"abcd");
    let id = unsafe {
        let session = mt_session_create(engine, &setup);
        mt_session_set_transport(engine, session, 2, 1);
        mt_session_set_web_endpoint(engine, session, &MTWebEndpoint { host: text(front), port, path: text("/apiw1"), address: text("127.0.0.1"), ws_path: text("/apiws") });
        let id = mt_engine_next_request_id(engine);
        mt_session_send(engine, session, &MTRequest { id, body: bytes(&body), flags: 0, expected_response_size: 0, invoke_after: 0 });
        id
    };
    let until = Instant::now() + Duration::from_secs(8);
    let mut ids = done.ids.lock().unwrap();
    while !ids.contains(&id) && Instant::now() < until {
        ids = done.news.wait_timeout(ids, Duration::from_millis(100)).unwrap().0;
    }
    ids.contains(&id)
}

#[test]
fn the_c_functions_carry_an_engine_and_trust_what_the_system_trusts() {
    let certificate = include_bytes!("../../engine/crates/mtproto-testserver/src/web_front/cert.der");
    let file = std::env::temp_dir().join(format!("client-native-{}.pem", std::process::id()));
    std::fs::write(&file, format!("-----BEGIN CERTIFICATE-----\n{}\n-----END CERTIFICATE-----\n", STANDARD.encode(certificate))).unwrap();
    unsafe { std::env::set_var("SSL_CERT_FILE", &file) };
    let server = TestServer::start(vec![random_key(9)], ServerOptions::default());
    let front = WebFront::start(server.address);
    let done: &'static Done = Box::leak(Box::default());
    let engine = unsafe { mt_engine_create(1, done as *const Done as *mut c_void, Some(heard), None) };
    unsafe { pc_carriers_attach(engine.cast()) };
    assert!(asks(engine, done, WEB_FRONT_NAME, front.address.port()));
    assert!(!asks(engine, done, "venus.other.test", front.address.port()), "the certificate is for another name");
    assert!(front.stats().requests.iter().all(|line| line.contains(WEB_FRONT_NAME)), "{:?}", front.stats());
    std::fs::remove_file(file).unwrap();
}

fn check(kind: i32, place: &str, port: u16, user: &str, key: &[u8], address: &str) -> i32 {
    unsafe { pc_proxy_check(kind, place.as_ptr(), place.len(), port, user.as_ptr(), user.len(), key.as_ptr(), key.len(), 2, address.as_ptr(), address.len()) }
}

#[test]
fn a_check_answers_with_the_time_or_the_reason() {
    let datacenter = "149.154.167.50:443";
    let proxy = TestServer::start(vec![], ServerOptions { socks5: true, ..Default::default() });
    assert!((0..5000).contains(&check(0, "127.0.0.1", proxy.address.port(), "", b"", datacenter)));
    assert!((0..5000).contains(&check(0, "127.0.0.1", proxy.address.port(), "user", b"right", datacenter)));
    assert_eq!(check(0, "127.0.0.1", proxy.address.port(), "user", b"wrong", datacenter), -6);
    assert_eq!(check(0, "127.0.0.1", 1, "", b"", datacenter), -2);
    assert_eq!(check(1, "127.0.0.1", proxy.address.port(), "", b"short", datacenter), -7);
    for (kind, place, address) in [(2, "proxy.example.com", datacenter), (9, "127.0.0.1", datacenter), (0, "127.0.0.1", "nowhere")] {
        assert_eq!(check(kind, place, 443, "", b"", address), -1);
    }
}
