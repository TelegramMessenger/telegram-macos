import Foundation

public enum EgressGuest {
    public static let relayPort = 3129
    public static let dnsPort = 5353

    public static let rules = """
    table inet harness_egress {
        chain redirect_out {
            type nat hook output priority -100; policy accept;
            meta skuid "hermes" ip daddr != 127.0.0.0/8 meta l4proto tcp redirect to :\(relayPort)
            meta skuid "hermes" udp dport 53 redirect to :\(dnsPort)
        }
        chain filter_out {
            type filter hook output priority 0; policy accept;
            meta skuid "hermes" meta nfproto ipv6 ip6 daddr != ::1 reject
            meta skuid "hermes" ip daddr != 127.0.0.0/8 meta l4proto udp udp dport != 53 reject
            meta skuid "hermes" tcp dport 53 reject
            meta skuid "hermes" ip daddr != 127.0.0.0/8 meta l4proto icmp reject
        }
    }
    """

    public static var relay: String {
        return relaySource.replacingOccurrences(of: "{{TRANSPORT}}", with: GuestGuardian.transport).replacingOccurrences(of: "{{TAINT}}", with: GuestGuardian.taint)
    }

    public static let relaySource = #"""
#!/usr/bin/env python3
import json
import os
import socket
import struct
import subprocess
import sys
import threading
import time

{{TRANSPORT}}
{{TAINT}}

RELAY_PORT = 3129
DNS_PORT = 5353
SO_ORIGINAL_DST = 80
NAMES = {}
NAMES_LOCK = threading.Lock()
SOCKETS = {"at": 0.0, "map": {}}
SOCKETS_LOCK = threading.Lock()


def log(text):
    try:
        subprocess.run(["/usr/local/bin/harness-log"], input=("egress: " + text).encode(), timeout=2)
    except Exception:
        pass


def hex_endpoint(address, port):
    try:
        packed = socket.inet_aton(address)
    except OSError:
        return set()
    v4 = "%08X:%04X" % (struct.unpack("<I", packed)[0], port)
    v6 = "0000000000000000FFFF0000%08X:%04X" % (struct.unpack("<I", packed)[0], port)
    return {v4, v6, "00000000:%04X" % port, "00000000000000000000000000000000:%04X" % port}


def socket_inode(kind, address, port):
    wanted = hex_endpoint(address, port)
    for name in (kind, kind + "6"):
        try:
            with open("/proc/net/" + name) as handle:
                next(handle)
                for line in handle:
                    parts = line.split()
                    if len(parts) > 9 and parts[1] in wanted and int(parts[7]) == HERMES:
                        return parts[9]
        except (OSError, StopIteration, ValueError):
            continue
    return None


def scan_sockets():
    found = {}
    for name in os.listdir("/proc"):
        if not name.isdigit():
            continue
        folder = "/proc/%s/fd" % name
        try:
            for fd in os.listdir(folder):
                try:
                    target = os.readlink(folder + "/" + fd)
                except OSError:
                    continue
                if target.startswith("socket:["):
                    found[target[8:-1]] = int(name)
        except OSError:
            continue
    return found


def owner_pid(inode):
    with SOCKETS_LOCK:
        now = time.monotonic()
        if inode in SOCKETS["map"] and now - SOCKETS["at"] < 1.0:
            return SOCKETS["map"][inode]
        if now - SOCKETS["at"] < 0.1:
            time.sleep(0.1 - (now - SOCKETS["at"]))
        SOCKETS["map"] = scan_sockets()
        SOCKETS["at"] = time.monotonic()
        return SOCKETS["map"].get(inode)


LIVE = {"at": 0.0, "value": False}


def windows_live():
    now = time.monotonic()
    if now - LIVE["at"] < 0.5:
        return LIVE["value"]
    value = False
    try:
        names = os.listdir(ROOT_CGROUP)
    except OSError:
        names = []
    for name in names:
        if not name.startswith("w") or name.endswith("-helpers"):
            continue
        try:
            with open(os.path.join(ROOT_CGROUP, name, "cgroup.procs")) as handle:
                if handle.read().strip():
                    value = True
                    break
        except OSError:
            continue
    LIVE["at"] = now
    LIVE["value"] = value
    return value


def process(kind, peer):
    inode = socket_inode(kind, peer[0], peer[1])
    pid = owner_pid(inode) if inode else None
    if not pid or not is_agent(pid):
        return {"known": False, "window": "", "label": "", "live": windows_live()}
    return {"known": True, "window": taint_window(pid) or "", "label": label(pid), "live": windows_live(), "fetch": git_fetch_only(pid)}


def decide(host, port, dns=False, who=None):
    body = json.dumps({"host": host, "port": port, "dns": dns, "process": who}).encode()
    try:
        status, data = privileged("POST", "/harness/egress", body, timeout=3 if dns else 200)
        return status == 200 and json.loads(data.decode() or "{}").get("allow") is True
    except Exception:
        return False


def is_address(text):
    try:
        socket.inet_pton(socket.AF_INET, text)
        return True
    except (OSError, ValueError):
        pass
    try:
        socket.inet_pton(socket.AF_INET6, text)
        return True
    except (OSError, ValueError):
        return False


def is_loopback(text):
    if text == "localhost" or text.endswith(".localhost") or text == "::1":
        return True
    try:
        return socket.inet_pton(socket.AF_INET, text)[0] == 127
    except (OSError, ValueError):
        return False


def kind(data):
    if data[:1] == b"\x16":
        return "tls"
    head = data.split(b"\r\n", 1)[0]
    parts = head.split(b" ")
    if len(parts) == 3 and parts[0].isalpha() and parts[0].isupper() and parts[2].startswith(b"HTTP/1."):
        return "http"
    return "other"


def complete(data):
    if data[:1] == b"\x16":
        return len(data) >= 5 and len(data) >= 5 + struct.unpack(">H", data[3:5])[0]
    return b"\r\n\r\n" in data


def peek(client, limit=16389, wait=3.0):
    deadline = time.time() + wait
    data = b""
    client.settimeout(0.3)
    try:
        while len(data) < limit and time.time() < deadline:
            try:
                data = client.recv(limit, socket.MSG_PEEK)
            except socket.timeout:
                continue
            if not data or complete(data) or (kind(data) == "other" and len(data) >= 16):
                break
            time.sleep(0.02)
    except OSError:
        pass
    client.settimeout(None)
    return data


def destination(first, address):
    sort = kind(first)
    if sort == "other":
        return (None, None) if is_loopback(address) else (address, address)
    named = server_name(first) if sort == "tls" else http_host(first)
    if not named or is_loopback(named):
        return None, None
    if is_address(named):
        return (named, address) if named == address else (None, None)
    return named, named


def server_name(data):
    try:
        if len(data) < 6 or data[0] != 0x16 or data[5] != 0x01:
            return None
        pos = 9 + 2 + 32
        pos += 1 + data[pos]
        pos += 2 + struct.unpack(">H", data[pos:pos + 2])[0]
        pos += 1 + data[pos]
        end = pos + 2 + struct.unpack(">H", data[pos:pos + 2])[0]
        pos += 2
        while pos + 4 <= end and pos + 4 <= len(data):
            kind, size = struct.unpack(">HH", data[pos:pos + 4])
            pos += 4
            if kind == 0 and size >= 5 and data[pos + 2] == 0:
                length = struct.unpack(">H", data[pos + 3:pos + 5])[0]
                return data[pos + 5:pos + 5 + length].decode("ascii", "ignore").lower() or None
            pos += size
    except Exception:
        return None
    return None


def http_host(data):
    try:
        head = data.split(b"\r\n\r\n", 1)[0].decode("latin-1")
        for line in head.split("\r\n")[1:]:
            if line.lower().startswith("host:"):
                return line[5:].strip().rsplit(":", 1)[0].strip("[]").lower() or None
    except Exception:
        return None
    return None


def copy(source, target):
    try:
        while True:
            chunk = source.recv(65536)
            if not chunk:
                break
            target.sendall(chunk)
    except OSError:
        pass
    for sock, how in ((target, socket.SHUT_WR), (source, socket.SHUT_RD)):
        try:
            sock.shutdown(how)
        except OSError:
            pass


def serve(client, peer):
    upstream = None
    try:
        who = process("tcp", peer)
        raw = client.getsockopt(socket.SOL_IP, SO_ORIGINAL_DST, 16)
        port = struct.unpack(">H", raw[2:4])[0]
        address = socket.inet_ntoa(raw[4:8])
        first = peek(client)
        name, target = destination(first, address)
        if not name or not target:
            log("blocked a connection to %s:%d whose name doesn't match its address" % (address, port))
            return
        if not decide(name, port, who=who):
            log("blocked %s:%d" % (name, port))
            return
        upstream = socket.create_connection((target, port), timeout=20)
        upstream.settimeout(None)
        other = threading.Thread(target=copy, args=(upstream, client), daemon=True)
        other.start()
        copy(client, upstream)
        other.join()
    except Exception as error:
        log("relay error: %s" % error)
    finally:
        for sock in (client, upstream):
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass


def relay():
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", RELAY_PORT))
    listener.listen(256)
    while True:
        client, peer = listener.accept()
        threading.Thread(target=serve, args=(client, peer), daemon=True).start()


def skip_name(packet, pos):
    while pos < len(packet):
        length = packet[pos]
        if length == 0:
            return pos + 1
        if length & 0xC0 == 0xC0:
            return pos + 2
        pos += 1 + length
    return pos


def question(packet):
    labels = []
    pos = 12
    while pos < len(packet) and packet[pos] != 0:
        length = packet[pos]
        if length & 0xC0 or pos + 1 + length > len(packet):
            return None, pos
        label = packet[pos + 1:pos + 1 + length]
        if any(byte >= 0x80 for byte in label):
            return None, pos
        labels.append(label.decode("ascii"))
        pos += 1 + length
    if pos >= len(packet):
        return None, pos
    return ".".join(labels).lower(), pos + 5


def acceptable(packet):
    if len(packet) < 17 or struct.unpack(">H", packet[4:6])[0] != 1:
        return None
    name, end = question(packet)
    return name if name and end <= len(packet) else None


def refuse(packet):
    flags = struct.unpack(">H", packet[2:4])[0]
    return packet[:2] + struct.pack(">H", (flags | 0x8000) & 0xFFF0 | 5) + b"\x00\x00" * 4


def remember(name, answer):
    try:
        count = struct.unpack(">H", answer[6:8])[0]
        pos = skip_name(answer, 12) + 4
        for _ in range(count):
            pos = skip_name(answer, pos)
            kind, _, _, size = struct.unpack(">HHIH", answer[pos:pos + 10])
            pos += 10
            if kind == 1 and size == 4:
                with NAMES_LOCK:
                    NAMES[socket.inet_ntoa(answer[pos:pos + 4])] = name
                    if len(NAMES) > 20000:
                        NAMES.clear()
            pos += size
    except Exception:
        pass


def refused(packet):
    flags = struct.unpack(">H", packet[2:4])[0]
    return packet[:2] + struct.pack(">H", (flags | 0x8000) & 0xFFF0 | 5) + packet[4:6] + b"\x00\x00\x00\x00\x00\x00" + packet[12:question(packet)[1]]


def upstream_resolver():
    for path in ("/run/systemd/resolve/resolv.conf", "/etc/resolv.conf"):
        try:
            for line in open(path):
                parts = line.split()
                if len(parts) >= 2 and parts[0] == "nameserver" and ":" not in parts[1]:
                    return parts[1]
        except OSError:
            continue
    return "127.0.0.53"


def answer(server, packet, client):
    name = acceptable(packet)
    if not name:
        server.sendto(refuse(packet), client)
        return
    if not decide(name, 53, dns=True, who=process("udp", client)):
        server.sendto(refused(packet), client)
        return
    forward = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    forward.settimeout(4)
    try:
        forward.sendto(packet, (upstream_resolver(), 53))
        reply, _ = forward.recvfrom(65535)
        if name:
            remember(name, reply)
        server.sendto(reply, client)
    except OSError:
        pass
    finally:
        forward.close()


def dns():
    server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    server.bind(("127.0.0.1", DNS_PORT))
    while True:
        packet, client = server.recvfrom(65535)
        if len(packet) > 12:
            threading.Thread(target=answer, args=(server, packet, client), daemon=True).start()


if __name__ == "__main__":
    threading.Thread(target=dns, daemon=True).start()
    log("guarding the agent's connections")
    relay()
"""#

    public static let unit = """
    [Unit]
    Description=Dictator egress guard for the agent's connections
    After=network.target harness-bridge.service
    Before=hermes-gateway.service

    [Service]
    ExecStart=/usr/bin/python3 /opt/harness-egress/egress.py
    Restart=always
    RestartSec=1

    [Install]
    WantedBy=multi-user.target
    """

    public static var bootScript: String {
        return """
        mkdir -p /opt/harness-egress
        cat > /opt/harness-egress/egress.py.new <<'HARNESS_EGRESS_RELAY'
        \(relay)
        HARNESS_EGRESS_RELAY
        cat > /etc/systemd/system/harness-egress.service <<'HARNESS_EGRESS_UNIT'
        \(unit)
        HARNESS_EGRESS_UNIT
        cat > /opt/harness-egress/rules.nft <<'HARNESS_EGRESS_RULES'
        \(rules)
        HARNESS_EGRESS_RULES
        changed=0
        if ! cmp -s /opt/harness-egress/egress.py.new /opt/harness-egress/egress.py; then
        mv /opt/harness-egress/egress.py.new /opt/harness-egress/egress.py
        changed=1
        else
        rm -f /opt/harness-egress/egress.py.new
        fi
        if ! command -v nft >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nftables >/var/log/harness-egress-apt.log 2>&1 || true
        fi
        systemctl daemon-reload
        systemctl enable harness-egress.service >/dev/null 2>&1 || true
        if [ "$changed" = 1 ]; then systemctl restart harness-egress.service; else systemctl start harness-egress.service; fi
        for attempt in $(seq 1 20); do ss -ltn 2>/dev/null | grep -q ':\(relayPort) ' && break; sleep 0.2; done
        if command -v nft >/dev/null 2>&1; then
        nft delete table inet harness_egress >/dev/null 2>&1 || true
        if nft -f /opt/harness-egress/rules.nft; then
        if ss -ltn 2>/dev/null | grep -q ':\(relayPort) '; then
        echo "egress: the agent's connections go through Dictator's guard" | /usr/local/bin/harness-log
        else
        echo "egress: the relay isn't listening, so the agent's connections are refused until it is" | /usr/local/bin/harness-log
        fi
        else
        iptables -I OUTPUT -m owner --uid-owner hermes ! -d 127.0.0.0/8 -j REJECT >/dev/null 2>&1 || systemctl stop hermes-gateway.service || true
        echo "egress: the firewall rules didn't load, so the agent's connections are blocked" | /usr/local/bin/harness-log
        fi
        else
        iptables -I OUTPUT -m owner --uid-owner hermes ! -d 127.0.0.0/8 -j REJECT >/dev/null 2>&1 || systemctl stop hermes-gateway.service || true
        echo "egress: nftables isn't available, so the agent's connections are blocked" | /usr/local/bin/harness-log
        fi

        """
    }
}
