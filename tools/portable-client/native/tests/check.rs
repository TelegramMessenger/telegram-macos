#[path = "support/relay.rs"]
mod relay;

use std::{
    io::{Read, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    sync::{Arc, atomic::Ordering},
    thread,
    time::{Duration, Instant},
};

use client_native::carriers::{Datacenter, Door, Failure, Network, Proxy, check};
use mtproto_core::transport::Socks5Auth;
use mtproto_testserver::{Blackhole, ServerOptions, TestServer};
use relay::{CERTIFICATE, NAME, TestRelay, trusting};

const CAPABILITY: &str = "MHLEY5PmW1GWqJkSrlmJpvJUiLhBH_QKy6yKg8a0JPk";
const PLAIN: [u8; 16] = [0x5a; 16];
const LIMIT: Duration = Duration::from_secs(8);
const PLAIN_SITE: &[&[u8]] = &[b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n"];

fn network(address: SocketAddr, certificate: Option<&'static [u8]>) -> Network {
    let config = trusting(certificate);
    Network { trust: Arc::new(move || Some(config.clone())), dial: Arc::new(move |_, _, _| TcpStream::connect(address).map_err(|_| Failure::Unreachable)) }
}

fn ask(network: &Network, proxy: Proxy, limit: Duration) -> Result<(), Failure> {
    let start = Instant::now();
    let time = check(network, &proxy, &Datacenter { id: 2, address: "149.154.167.50:443".parse().unwrap() }, limit)?;
    assert!(time <= start.elapsed());
    Ok(())
}

fn ask_directly(proxy: Proxy) -> Result<(), Failure> {
    ask(&Network::system(), proxy, LIMIT)
}

fn mtp(address: SocketAddr, secret: &[u8]) -> Proxy {
    Proxy::Mtp { host: address.ip().to_string(), port: address.port(), secret: secret.to_vec() }
}

fn socks(address: SocketAddr, password: Option<&str>) -> Proxy {
    let login = password.map(|password| Socks5Auth { username: "user".into(), password: password.into() });
    Proxy::Socks5 { host: address.ip().to_string(), port: address.port(), login }
}

fn web(host: &str, capability: &str) -> Proxy {
    Proxy::Web { door: Door::new(&format!("https://{host}/?bridge={capability}")).unwrap(), secret: PLAIN.to_vec() }
}

fn scripted(answers: &'static [&'static [u8]]) -> SocketAddr {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    thread::spawn(move || {
        for mut socket in listener.incoming().flatten() {
            for answer in answers {
                let _ = socket.read(&mut [0u8; 4096]);
                let _ = socket.write_all(answer);
            }
            let _ = socket.read(&mut [0u8; 4096]);
        }
    });
    address
}

fn server(options: ServerOptions) -> TestServer {
    TestServer::start(vec![], options)
}

#[test]
fn a_working_proxy_of_every_kind_reaches_a_datacenter() {
    let fake_tls = [&[0xee][..], &PLAIN, b"www.example.com"].concat();
    for secret in [PLAIN.to_vec(), [&[0xdd][..], &PLAIN].concat(), fake_tls] {
        let proxy = server(ServerOptions { secret: Some(secret.clone()), ..Default::default() });
        assert_eq!(ask_directly(mtp(proxy.address, &secret)), Ok(()), "{:#x}", secret[0]);
    }
    let proxy = server(ServerOptions { socks5: true, ..Default::default() });
    assert_eq!(ask_directly(socks(proxy.address, None)), Ok(()));
    assert_eq!(ask_directly(socks(proxy.address, Some("right"))), Ok(()));
    let backend = server(ServerOptions { secret: Some(PLAIN.to_vec()), ..Default::default() });
    for mode in ["https", "https-lanes", "websocket", "websocket-lanes"] {
        let relay = TestRelay::start(mode, "/", CAPABILITY, backend.address);
        assert_eq!(ask(&network(relay.address, Some(CERTIFICATE)), web(NAME, CAPABILITY), LIMIT), Ok(()), "{mode}");
        let stats = relay.stats();
        assert_eq!((stats.sessions, stats.opened, stats.violations), (1, 1, vec![]), "{mode}");
        assert_eq!(stats.deleted, usize::from(mode != "websocket"), "{mode}: the check leaves no session behind");
    }
}

#[test]
fn an_address_that_leads_nowhere_is_told_apart() {
    let closed = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
    let proxies: [fn(&str, u16) -> Proxy; 3] = [
        |host, port| Proxy::Socks5 { host: host.into(), port, login: None },
        |host, port| Proxy::Mtp { host: host.into(), port, secret: PLAIN.to_vec() },
        |host, _| web(host, CAPABILITY),
    ];
    for proxy in proxies {
        assert_eq!(ask_directly(proxy("proxy.invalid", 443)), Err(Failure::Name));
    }
    for host in ["invalid", "proxy.InVaLiD.", "one.two.invalid"] {
        assert_eq!((Network::system().dial)(host, 443, Instant::now() + LIMIT).unwrap_err(), Failure::Name);
    }
    assert_eq!(ask_directly(socks(closed, None)), Err(Failure::Unreachable));
    assert_eq!(ask_directly(mtp(closed, &PLAIN)), Err(Failure::Unreachable));
    assert_eq!(ask(&network(closed, None), web(NAME, CAPABILITY), LIMIT), Err(Failure::Unreachable));
    let silent = Blackhole::start();
    for proxy in [socks(silent.address, None), mtp(silent.address, &PLAIN), web(NAME, CAPABILITY)] {
        let start = Instant::now();
        assert_eq!(ask(&network(silent.address, None), proxy, Duration::from_millis(300)), Err(Failure::Silent));
        assert!(start.elapsed() < Duration::from_secs(2));
    }
}

#[test]
fn a_relay_needs_a_certificate_for_its_name_from_a_trusted_authority() {
    let relay = TestRelay::start("https", "/", CAPABILITY, scripted(&[]));
    assert_eq!(ask(&network(relay.address, None), web(NAME, CAPABILITY), LIMIT), Err(Failure::Certificate));
    assert_eq!(ask(&network(relay.address, Some(CERTIFICATE)), web("relay.other.test", CAPABILITY), LIMIT), Err(Failure::Certificate));
    let system = Network { trust: Network::system().trust, ..network(relay.address, None) };
    assert_eq!(ask(&system, web(NAME, CAPABILITY), LIMIT), Err(Failure::Certificate));
    assert_eq!(relay.stats().pages, 0, "nothing was asked of a server that did not prove its name");
    for answers in [PLAIN_SITE, &[]] {
        assert_eq!(ask(&network(scripted(answers), Some(CERTIFICATE)), web(NAME, CAPABILITY), LIMIT), Err(Failure::Secure));
    }
}

#[test]
fn refused_credentials_are_told_apart() {
    let proxy = server(ServerOptions { socks5: true, ..Default::default() });
    assert_eq!(ask_directly(socks(proxy.address, Some("wrong"))), Err(Failure::Login));
    assert_eq!(ask_directly(socks(scripted(&[&[5, 0xff]]), None)), Err(Failure::Login));
    let (right, wrong) = [PLAIN, [0x5b; 16]].map(|key| [&[0xee][..], &key, NAME.as_bytes()].concat()).into();
    let proxy = server(ServerOptions { secret: Some(right), ..Default::default() });
    assert_eq!(ask_directly(mtp(proxy.address, &wrong)), Err(Failure::Secret), "the proxy closes the connection");
    let site = TestRelay::start("https", "/", CAPABILITY, scripted(&[]));
    assert_eq!(ask_directly(mtp(site.address, &wrong)), Err(Failure::Secret), "the proxy passes strangers on to a web site");
    assert_eq!(ask_directly(mtp(proxy.address, &[1; 5])), Err(Failure::Secret), "no secret at all");
    assert_eq!(ask(&network(site.address, Some(CERTIFICATE)), web(NAME, &CAPABILITY.replace('M', "N")), LIMIT), Err(Failure::Secret));
}

#[test]
fn a_server_that_is_no_proxy_or_cannot_reach_telegram_is_told_apart() {
    assert_eq!(ask_directly(socks(scripted(PLAIN_SITE), None)), Err(Failure::Protocol));
    assert_eq!(ask_directly(mtp(scripted(PLAIN_SITE), &[&[0xee][..], &PLAIN, b"a.b"].concat())), Err(Failure::Protocol));
    assert_eq!(ask_directly(socks(scripted(&[&[5, 0], &[5, 5, 0, 1, 0, 0, 0, 0, 0, 0]]), None)), Err(Failure::Telegram));
    assert_eq!(ask_directly(socks(scripted(&[&[5, 0], &[5, 0, 0, 1, 0, 0, 0, 0, 0, 0]]), None)), Err(Failure::Telegram));
    let closed = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
    for mode in ["https", "https-lanes", "websocket", "websocket-lanes"] {
        let relay = TestRelay::start(mode, "/", CAPABILITY, closed);
        assert_eq!(ask(&network(relay.address, Some(CERTIFICATE)), web(NAME, CAPABILITY), LIMIT), Err(Failure::Telegram), "{mode}");
    }
    let relay = TestRelay::start("https", "/", CAPABILITY, closed);
    relay.switches.silent.store(true, Ordering::Relaxed);
    assert_eq!(ask(&network(relay.address, Some(CERTIFICATE)), web(NAME, CAPABILITY), Duration::from_millis(500)), Err(Failure::Silent));
}

#[test]
fn a_silent_socks5_or_mtproto_proxy_times_out() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let _server = std::thread::spawn(move || {
        let mut held = Vec::new();
        for stream in listener.incoming().take(2) {
            if let Ok(socket) = stream {
                held.push(socket);
            }
        }
        std::thread::sleep(Duration::from_secs(2));
    });
    let short = Duration::from_millis(250);
    assert_eq!(ask(&network(address, None), socks(address, None), short), Err(Failure::Silent));
    assert_eq!(ask(&network(address, None), mtp(address, &[&[0xee][..], &PLAIN, b"a.b"].concat()), short), Err(Failure::Silent));
}
