use super::random::Random;

const SCHEMES: [&str; 22] = [
    "https",
    "https",
    "https",
    "http",
    "http",
    "tg",
    "tg",
    "HTTPS",
    "Http",
    "ton",
    "tonsite",
    "ftp",
    "mailto",
    "javascript",
    "x-apple",
    "file",
    "",
    "1a",
    "h\u{301}ttp",
    "ht tp",
    "data",
    "addressbook",
];
const USERS: [&str; 10] = ["", "", "", "", "", "", "user@", "user:pass@", "a@b@", "%41@"];
const HOSTS: [&str; 40] = [
    "example.org",
    "example.org",
    "a.b",
    "a",
    "",
    "Example.ORG",
    "ex-ample.org",
    "-a.org",
    "a-.org",
    "a..b",
    ".a",
    "a.",
    "123",
    "1.2.3.4",
    "[::1]",
    "[::1%25en0]",
    "[::1%en0]",
    "[",
    "]",
    "[a",
    "a]",
    "a_b.org",
    "a%41b.org",
    "a%00b",
    "a%FFb.org",
    "a%b.org",
    "%",
    "a b.org",
    "a\u{301}.org",
    "пример.рф",
    "bücher.example",
    "例え.jp",
    "xn--e1afmkfd.xn--p1ai",
    "faß.de",
    "a<b",
    "a\\b",
    "a\0b",
    "a%2Fb",
    "a!$&'()*+,;=b",
    "exam\tple.org",
];
const PORTS: [&str; 10] = ["", "", "", "", "", ":", ":80", ":99999999", ":a", ":-1"];
const TAILS: [&str; 28] = [
    "",
    "",
    "/",
    "/path",
    "/path?a=b&c=d",
    "/%41%20",
    "/%4",
    "/%zz",
    "/a b",
    "/путь",
    "/a#b",
    "/a#b#c",
    "?a",
    "#",
    "//",
    "/a[b]",
    "/a|b",
    "/a^b`",
    "/a\"b",
    "/a\\b",
    "/a\u{301}",
    "/\u{202E}a",
    "/\u{2028}",
    "/a\u{200B}",
    "/a\nb",
    "/a?b#c?d",
    "/a:b@c",
    "/😀",
];
const WHOLE: [&str; 18] = [
    "tg://resolve?domain=a",
    "tg:resolve?domain=a",
    "tg:",
    "tg://",
    "https:",
    "https:/",
    "https://",
    "https:///a",
    "http:example.org",
    "//example.org",
    "example.org",
    "/a",
    "",
    ":",
    "h",
    "https:\\\\example.org",
    " https://example.org",
    "https://example.org ",
];

pub fn link(random: &mut Random) -> String {
    if random.one_in(12) {
        return random.pick(&WHOLE).into();
    }
    let mut parts = [SCHEMES.as_slice(), &["://"], &USERS, &HOSTS, &PORTS, &TAILS].map(|parts| random.pick(parts));
    if random.one_in(30) {
        parts[1] = random.pick(&[":", ":/", ":///", "//", ": //", ":\u{301}//"]);
    }
    let mut link = parts.concat();
    if random.one_in(40) {
        link += &"a".repeat(random.pick(&[8190, 8191, 8192, 8193]) - link.len());
    }
    link
}
