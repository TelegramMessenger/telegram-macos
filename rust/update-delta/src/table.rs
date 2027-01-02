const MAX_DEPTH: usize = 256;
const MAX_ELEMENTS: usize = 4_000_000;
const MAX_ATTRIBUTES: usize = 64;

#[derive(Default, Clone, Copy)]
struct Span {
    start: u32,
    end: u32,
}

impl Span {
    fn new(start: usize, end: usize) -> Self {
        Self {
            start: start as u32,
            end: end as u32,
        }
    }

    fn get(self, bytes: &[u8]) -> &[u8] {
        &bytes[self.start as usize..self.end as usize]
    }
}

struct Element {
    name: Span,
    text: Span,
    attribute: Span,
    next: u32,
}

#[derive(Default)]
pub(crate) struct Table<'a> {
    source: &'a [u8],
    text: Vec<u8>,
    attributes: Vec<u8>,
    elements: Vec<Element>,
}

#[derive(Clone, Copy)]
pub(crate) struct Node<'a> {
    table: &'a Table<'a>,
    index: usize,
}

impl<'a> Node<'a> {
    fn element(self) -> &'a Element {
        &self.table.elements[self.index]
    }

    pub fn name(self) -> &'a [u8] {
        self.element().name.get(self.table.source)
    }

    pub fn text(self) -> &'a [u8] {
        self.element().text.get(&self.table.text)
    }

    pub fn trimmed(self) -> &'a [u8] {
        self.text().trim_ascii()
    }

    pub fn attribute(self) -> Option<&'a [u8]> {
        let span = self.element().attribute;
        (span.start != u32::MAX).then(|| span.get(&self.table.attributes))
    }

    pub fn children(self) -> impl Iterator<Item = Self> {
        let mut index = self.index + 1;
        std::iter::from_fn(move || {
            if index >= self.element().next as usize {
                return None;
            }
            let child = Self { index, ..self };
            index = child.element().next as usize;
            Some(child)
        })
    }
}

const NAME_START: [bool; 256] = {
    let mut table = [false; 256];
    let mut i = 0;
    while i < 256 {
        let b = i as u8;
        table[i] = b.is_ascii_alphabetic() || b == b'_';
        i += 1;
    }
    table
};

const NAME_CONT: [bool; 256] = {
    let mut table = [false; 256];
    let mut i = 0;
    while i < 256 {
        let b = i as u8;
        table[i] = NAME_START[i] || matches!(b, b'0'..=b':' | b'-' | b'.');
        i += 1;
    }
    table
};

const SPACE: [bool; 256] = {
    let mut table = [false; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = (i as u8).is_ascii_whitespace();
        i += 1;
    }
    table
};

const ASCII_ALLOWED: [bool; 128] = {
    let mut table = [false; 128];
    let mut i = 0;
    while i < 128 {
        let b = i as u8;
        table[i] = matches!(b, b'\t' | b'\r' | b'\n' | b' '..=0x7f);
        i += 1;
    }
    table
};

fn allowed(c: char) -> bool {
    matches!(c, '\t' | '\r' | '\n') || (c >= ' ' && c != '\u{fffe}' && c != '\u{ffff}')
}

#[inline(always)]
fn has_byte(word: u64, byte: u8) -> u64 {
    let x = word ^ u64::from_le_bytes([byte; 8]);
    x.wrapping_sub(0x0101_0101_0101_0101) & !x & 0x8080_8080_8080_8080
}

#[inline(always)]
fn eq_byte(word: u64, byte: u8) -> u64 {
    let x = word ^ u64::from_le_bytes([byte; 8]);
    let t = (x & 0x7f7f_7f7f_7f7f_7f7f).wrapping_add(0x7f7f_7f7f_7f7f_7f7f);
    !(t | x | 0x7f7f_7f7f_7f7f_7f7f)
}

fn all_allowed(source: &[u8]) -> bool {
    const HIGH: u64 = 0x8080_8080_8080_8080;
    const LOW: u64 = 0x2020_2020_2020_2020;
    let mut i = 0;
    while i < source.len() {
        if let Some(chunk) = source[i..].first_chunk::<8>() {
            let w = u64::from_le_bytes(*chunk);
            if (w & HIGH) == 0 {
                if (w.wrapping_sub(LOW) & HIGH) == 0 {
                    i += 8;
                    continue;
                }
                let m = w | ((eq_byte(w, b'\n') | eq_byte(w, b'\r') | eq_byte(w, b'\t')) >> 2);
                if (m.wrapping_sub(LOW) & HIGH) == 0 {
                    i += 8;
                    continue;
                }
            }
        }
        let b = source[i];
        if b < 0x80 {
            if !ASCII_ALLOWED[b as usize] {
                return false;
            }
            i += 1;
        } else {
            let width = match b {
                0xc2..=0xdf => 2,
                0xe0..=0xef => 3,
                0xf0..=0xf4 => 4,
                _ => return false,
            };
            let Some(seq) = source.get(i..i + width) else {
                return false;
            };
            let Ok(s) = str::from_utf8(seq) else {
                return false;
            };
            if !s.chars().all(allowed) {
                return false;
            }
            i += width;
        }
    }
    true
}

#[inline]
fn find_text_special(bytes: &[u8]) -> usize {
    let mut i = 0;
    let (chunks, tail) = bytes.as_chunks::<8>();
    for chunk in chunks {
        let w = u64::from_le_bytes(*chunk);
        let mask = has_byte(w, b'<') | has_byte(w, b']') | has_byte(w, b'&') | has_byte(w, b'\r');
        if mask != 0 {
            return i + (mask.trailing_zeros() as usize >> 3);
        }
        i += 8;
    }
    for &b in tail {
        if matches!(b, b'<' | b']' | b'&' | b'\r') {
            return i;
        }
        i += 1;
    }
    i
}

#[inline]
fn find_attr_special(bytes: &[u8], quote: u8) -> usize {
    let mut i = 0;
    let (chunks, tail) = bytes.as_chunks::<8>();
    for chunk in chunks {
        let w = u64::from_le_bytes(*chunk);
        let mask = has_byte(w, quote)
            | has_byte(w, b'<')
            | has_byte(w, b'&')
            | has_byte(w, b'\r')
            | has_byte(w, b'\n')
            | has_byte(w, b'\t');
        if mask != 0 {
            return i + (mask.trailing_zeros() as usize >> 3);
        }
        i += 8;
    }
    for &b in tail {
        if b == quote || matches!(b, b'<' | b'&' | b'\r' | b'\n' | b'\t') {
            return i;
        }
        i += 1;
    }
    i
}

#[inline]
fn find_byte(bytes: &[u8], needle: u8) -> Option<usize> {
    let mut i = 0;
    let (chunks, tail) = bytes.as_chunks::<8>();
    for chunk in chunks {
        let mask = has_byte(u64::from_le_bytes(*chunk), needle);
        if mask != 0 {
            return Some(i + (mask.trailing_zeros() as usize >> 3));
        }
        i += 8;
    }
    tail.iter().position(|&b| b == needle).map(|j| i + j)
}

fn name_start(b: u8) -> bool {
    NAME_START[b as usize]
}

struct Reader<'a> {
    input: &'a [u8],
    position: usize,
}

impl<'a> Reader<'a> {
    fn rest(&self) -> &'a [u8] {
        &self.input[self.position..]
    }

    fn take(&mut self, token: &[u8]) -> bool {
        if !self.rest().starts_with(token) {
            return false;
        }
        self.position += token.len();
        true
    }

    fn spaces(&mut self) -> bool {
        let bytes = &self.input[self.position..];
        let mut len = 0;
        while let Some(&byte) = bytes.get(len) {
            if !SPACE[byte as usize] {
                break;
            }
            len += 1;
        }
        self.position += len;
        len != 0
    }

    fn name(&mut self) -> Option<&'a [u8]> {
        let bytes = &self.input[self.position..];
        if !NAME_START[*bytes.first()? as usize] {
            return None;
        }
        let mut len = 1;
        while let Some(&byte) = bytes.get(len) {
            if !NAME_CONT[byte as usize] {
                break;
            }
            len += 1;
        }
        self.position += len;
        Some(&bytes[..len])
    }

    fn through(&mut self, token: &[u8]) -> Option<&'a [u8]> {
        let rest = self.rest();
        let first = token[0];
        let tail = &token[1..];
        let mut offset = 0;
        loop {
            let rel = find_byte(&rest[offset..], first)?;
            let pos = offset + rel;
            let after = rest.get(pos + 1..)?;
            if after.starts_with(tail) {
                self.position += pos + token.len();
                return Some(&rest[..pos]);
            }
            offset = pos + 1;
        }
    }

    fn reference(&mut self) -> Option<char> {
        let rest = self.rest();
        let limit = rest.len().min(17);
        let end = rest[..limit].iter().position(|&b| b == b';')?;
        let name = &rest[..end];
        self.position += end + 1;
        let c = match name {
            b"lt" => '<',
            b"gt" => '>',
            b"amp" => '&',
            b"apos" => '\'',
            b"quot" => '"',
            _ => {
                let digits = name.strip_prefix(b"#")?;
                let (digits, radix) = match digits.strip_prefix(b"x") {
                    Some(hex) => (hex, 16),
                    None => (digits, 10),
                };
                if matches!(digits.first(), Some(b'+' | b'-')) {
                    return None;
                }
                char::from_u32(u32::from_str_radix(str::from_utf8(digits).ok()?, radix).ok()?)?
            }
        };
        allowed(c).then_some(c)
    }

    fn value(&mut self, output: &mut Vec<u8>, terminator: u8, store: bool) -> Option<()> {
        let attribute = terminator != b'<';
        let input = self.input;
        let mut pos = self.position;
        let mut start = pos;
        loop {
            let rest = &input[pos..];
            let skip = if attribute {
                find_attr_special(rest, terminator)
            } else {
                find_text_special(rest)
            };
            let idx = pos + skip;
            let &byte = input.get(idx)?;
            if byte == terminator {
                if store && idx > start {
                    output.extend_from_slice(&input[start..idx]);
                }
                self.position = idx;
                return Some(());
            }
            match byte {
                b'<' => return None,
                b']' => {
                    if input.get(idx + 1..idx + 3) == Some(b"]>") {
                        return None;
                    }
                    pos = idx + 1;
                }
                b'&' => {
                    if store && idx > start {
                        output.extend_from_slice(&input[start..idx]);
                    }
                    self.position = idx + 1;
                    let ch = self.reference()?;
                    if store {
                        output.extend_from_slice(ch.encode_utf8(&mut [0; 4]).as_bytes());
                    }
                    pos = self.position;
                    start = pos;
                }
                b'\r' => {
                    if store {
                        if idx > start {
                            output.extend_from_slice(&input[start..idx]);
                        }
                        output.push(if attribute { b' ' } else { b'\n' });
                    }
                    pos = idx + 1 + usize::from(input.get(idx + 1) == Some(&b'\n'));
                    start = pos;
                }
                b'\n' | b'\t' => {
                    if store {
                        if idx > start {
                            output.extend_from_slice(&input[start..idx]);
                        }
                        output.push(b' ');
                    }
                    pos = idx + 1;
                    start = pos;
                }
                _ => pos = idx + 1,
            }
        }
    }

    fn attributes(
        &mut self,
        output: &mut Vec<u8>,
        wanted: &[u8],
        declaration: bool,
    ) -> Option<Span> {
        let mut count = 0;
        let mut found = Span {
            start: u32::MAX,
            end: 0,
        };
        if !declaration && matches!(self.rest().first(), Some(b'/' | b'>')) {
            return Some(found);
        }
        let mut names = [&[][..]; MAX_ATTRIBUTES];
        loop {
            let separated = self.spaces();
            if !name_start(*self.rest().first()?) {
                break;
            }
            if !separated || count == MAX_ATTRIBUTES {
                return None;
            }
            let name = self.name()?;
            if names[..count].contains(&name) {
                return None;
            }
            names[count] = name;
            self.spaces();
            if !self.take(b"=") {
                return None;
            }
            self.spaces();
            let quote = *self.rest().first()?;
            if !matches!(quote, b'\'' | b'"') {
                return None;
            }
            self.position += 1;
            let start = output.len();
            let store = declaration || name == wanted;
            self.value(output, quote, store)?;
            self.position += 1;
            if declaration {
                let value = &output[start..];
                match (count, name) {
                    (0, b"version")
                        if value.starts_with(b"1.")
                            && value.len() > 2
                            && value[2..].iter().all(u8::is_ascii_digit) => {}
                    (1, b"encoding") if value.eq_ignore_ascii_case(b"UTF-8") => (),
                    (1 | 2, b"standalone") if matches!(value, b"yes" | b"no") => (),
                    _ => return None,
                }
            }
            if name == wanted {
                found = Span::new(start, output.len());
            } else if store {
                output.truncate(start);
            }
            count += 1;
        }
        if declaration && count == 0 {
            return None;
        }
        Some(found)
    }
}

impl<'a> Table<'a> {
    pub fn root(&self) -> Node<'_> {
        Node {
            table: self,
            index: 0,
        }
    }

    pub fn parse(source: &'a [u8]) -> Option<Self> {
        if source.len() >= u32::MAX as usize {
            return None;
        }
        let body = source.strip_prefix(b"\xef\xbb\xbf").unwrap_or(source);
        if !all_allowed(body) {
            return None;
        }
        let mut table = Self {
            source,
            ..Self::default()
        };
        let mut reader = Reader {
            input: body,
            position: 0,
        };
        if reader.rest().starts_with(b"<?xml")
            && reader.rest().get(5).is_some_and(|&b| SPACE[b as usize])
        {
            reader.position += 5;
            reader.attributes(&mut table.attributes, b"", true)?;
            if !reader.take(b"?>") {
                return None;
            }
        }
        let bom_offset = source.len() - body.len();
        let mut stack: Vec<usize> = Vec::new();
        while reader.position < reader.input.len() {
            if reader.input[reader.position] != b'<' {
                if stack.is_empty() {
                    if !reader.spaces() {
                        return None;
                    }
                } else {
                    reader.value(&mut table.text, b'<', true)?;
                }
                continue;
            }
            reader.position += 1;
            match reader.input.get(reader.position).copied()? {
                b'/' => {
                    reader.position += 1;
                    let next = table.elements.len() as u32;
                    let element = &mut table.elements[stack.pop()?];
                    if reader.name()? != element.name.get(source) {
                        return None;
                    }
                    reader.spaces();
                    if !reader.take(b">") {
                        return None;
                    }
                    element.text.end = table.text.len() as u32;
                    element.next = next;
                }
                b'!' => {
                    reader.position += 1;
                    if reader.take(b"--") {
                        reader.through(b"--")?;
                        if !reader.take(b">") {
                            return None;
                        }
                    } else if reader.take(b"[CDATA[") {
                        stack.last()?;
                        let mut data = reader.through(b"]]>")?;
                        while let Some(pos) = find_byte(data, b'\r') {
                            table.text.extend_from_slice(&data[..pos]);
                            table.text.push(b'\n');
                            let after = &data[pos + 1..];
                            data = after.strip_prefix(b"\n").unwrap_or(after);
                        }
                        table.text.extend_from_slice(data);
                    } else {
                        return None;
                    }
                }
                b'?' => {
                    reader.position += 1;
                    if reader.name()?.eq_ignore_ascii_case(b"xml") {
                        return None;
                    }
                    if !reader.spaces() && !reader.rest().starts_with(b"?>") {
                        return None;
                    }
                    reader.through(b"?>")?;
                }
                _ => {
                    let index = table.elements.len();
                    if (stack.is_empty() && index != 0)
                        || index >= MAX_ELEMENTS
                        || stack.len() >= MAX_DEPTH
                    {
                        return None;
                    }
                    let start = reader.position;
                    let name = reader.name()?;
                    if name.contains(&b':') {
                        return None;
                    }
                    let attribute = match reader.input.get(reader.position).copied() {
                        Some(b'/' | b'>') => Span {
                            start: u32::MAX,
                            end: 0,
                        },
                        _ => {
                            let wanted: &[u8] = match name {
                                b"subdoc" => b"subdoc_name",
                                b"name" => b"enctype",
                                b"archived-checksum" | b"extracted-checksum" | b"encoding" => {
                                    b"style"
                                }
                                _ => b"",
                            };
                            reader.attributes(&mut table.attributes, wanted, false)?
                        }
                    };
                    if !reader.take(b"/") {
                        stack.push(index);
                    }
                    if !reader.take(b">") {
                        return None;
                    }
                    let pos = table.text.len();
                    table.elements.push(Element {
                        name: Span::new(bom_offset + start, bom_offset + start + name.len()),
                        text: Span::new(pos, pos),
                        attribute,
                        next: index as u32 + 1,
                    });
                }
            }
        }
        (stack.is_empty() && !table.elements.is_empty()).then_some(table)
    }
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn malformed_tables() {
        for text in [
            "",
            "text",
            "<xar>",
            "<xar></toc>",
            "<xar/><xar/>",
            "<!DOCTYPE xar><xar/>",
            "<xar a=b/>",
            "<xar a='1' a='2'/>",
            "<xar a='<'/>",
            "<xar>&other;</xar>",
            "<xar>&#0;</xar>",
            "<xar>&#xD800;</xar>",
            "<xar>]]></xar>",
            "<xar><!-- a -- b --></xar>",
            "<xar><![CDATA[</xar>",
            "<?xml version='1.0' encoding='UTF-16'?><xar/>",
            " <?xml version='1.0'?><xar/>",
            "<xar>\u{1}</xar>",
            "<xar/>text",
            "<?xml version='1.0' encoded='UTF-8'?><xar/>",
            "<?xml encoding='UTF-8' version='1.0'?><xar/>",
            "<?xml version='1.0' standalone='maybe'?><xar/>",
            "<?a&b?><xar/>",
            "<?xml version='1.0+'?><xar/>",
            "<?xml version='1.'?><xar/>",
            "<x:xar/>",
            "<xar><",
            "<xar>&#x110000;</xar>",
            "<xar>&#-1;</xar>",
            "<xar>&#x+41;</xar>",
            "<xar>\u{fffe}</xar>",
            "<xar>\u{ffff}</xar>",
            "<xar><!--",
            "<xar a='",
            "<?xml version='1.0'?>",
            "<x>\t\x08 </x>",
            "<x>\n\x00 </x>",
            "<x>\r\x1f </x>",
        ] {
            assert!(Table::parse(text.as_bytes()).is_none(), "{text}")
        }
        for invalid in [
            &[0xff][..],
            &[0xc0, 0x80],
            &[0xed, 0xa0, 0x80],
            &[0xf4, 0x90, 0x80, 0x80],
            &[0xe2, 0x82],
        ] {
            assert!(Table::parse(&[b"<xar>", invalid, b"</xar>"].concat()).is_none());
        }
        let valid = "\u{feff}<?xml version='1.0' encoding=\"utf-8\"?>\n<!-- é -->\n<xar a='&lt;'>é<b/></xar>\n";
        assert_eq!(
            Table::parse(valid.as_bytes()).unwrap().root().text(),
            "é".as_bytes()
        );
    }

    #[test]
    fn text_and_attribute_normalization() {
        let xml = b"<?xml version='1.0' encoding='UTF-8' standalone='yes'?><name x='y' enctype='a\tb\r\nc&#13;'>A\r\nB<!--x--><?pi?><b>&lt;&#65;&gt;</b><![CDATA[&\r]]>&apos;&quot;</name>";
        let table = Table::parse(xml).unwrap();
        assert_eq!(table.root().text(), b"A\nB<A>&\n'\"");
        assert_eq!(table.root().attribute().unwrap(), b"a b c\r");
        for n in [15, 16] {
            let text = format!("<x>&#{}65;</x>", "0".repeat(n - 3));
            assert_eq!(Table::parse(text.as_bytes()).unwrap().root().text(), b"A");
        }
        assert!(Table::parse(b"<a>&#0000000000000065;</a>").is_none());
    }

    #[test]
    fn nesting_and_attributes() {
        for depth in [256, 257, 300] {
            let xml = "<xar>".repeat(depth) + &"</xar>".repeat(depth);
            assert_eq!(Table::parse(xml.as_bytes()).is_some(), depth == 256);
        }
        for count in [64, 65] {
            let attributes = (0..count).map(|i| format!(" a{i}='1'")).collect::<String>();
            assert_eq!(
                Table::parse(format!("<x{attributes}/>").as_bytes()).is_some(),
                count == 64
            );
        }
    }

    #[test]
    fn element_count() {
        let mut xml = String::from("<x>");
        xml.push_str(&"<z/>".repeat(3_999_999));
        xml.push_str("</x>");
        assert!(Table::parse(xml.as_bytes()).is_some());
        xml.insert_str(3, "<z/>");
        assert!(Table::parse(xml.as_bytes()).is_none());
    }
}
