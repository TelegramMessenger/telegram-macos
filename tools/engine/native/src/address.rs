use std::net::{IpAddr, UdpSocket};

#[repr(C)]
#[derive(Debug, Default, PartialEq)]
pub struct LocalAddress {
    bytes: [u8; 16],
}

impl From<IpAddr> for LocalAddress {
    fn from(address: IpAddr) -> Self {
        let bytes = match address {
            IpAddr::V4(address) => address.to_ipv6_mapped().octets(),
            IpAddr::V6(address) => address.octets(),
        };
        Self { bytes }
    }
}

fn local(target: &str, any: &str) -> Option<IpAddr> {
    let socket = UdpSocket::bind(any).ok()?;
    socket.connect(target).ok()?;
    socket.local_addr().ok().map(|address| address.ip())
}

fn outward() -> Option<IpAddr> {
    local("192.0.2.1:9", "0.0.0.0:0").or_else(|| local("[2001:db8::1]:9", "[::]:0"))
}

#[unsafe(no_mangle)]
pub extern "C" fn pc_local_address() -> LocalAddress {
    outward().map(LocalAddress::from).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asks_the_routes_of_the_system() {
        let inside = local("127.0.0.1:9", "0.0.0.0:0");
        assert_eq!(inside, Some(IpAddr::from([127, 0, 0, 1])));
        assert_eq!(local("nowhere", "0.0.0.0:0"), None);
        assert_eq!(inside.map(LocalAddress::from), Some(LocalAddress { bytes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 127, 0, 0, 1] }));
        assert_eq!(outward().is_some(), pc_local_address() != LocalAddress::default());
        assert_eq!(outward().map(LocalAddress::from).unwrap_or_default(), pc_local_address());
    }
}
