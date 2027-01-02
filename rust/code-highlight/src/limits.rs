use std::ops::Range;

use crate::kind::TokenKind;
use crate::languages::SUPPORTED;

pub const MAXIMUM_CODE_BYTES: usize = 64 * 1024;
pub const MAXIMUM_SPANS: usize = 16 * 1024;
pub const MAXIMUM_REPLY_BYTES: usize = MAXIMUM_SPANS * 12;
pub const MAXIMUM_REQUEST_BYTES: usize = MAXIMUM_CODE_BYTES + 69;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Span {
    pub range: Range<usize>,
    pub kind: TokenKind,
}

pub fn normalized_language(language: &str) -> Option<String> {
    if language.is_empty() || language.len() > 64 {
        return None;
    }
    let normalized = language.to_lowercase();
    let label = normalized.strip_prefix("diff-");
    let name = label.unwrap_or(&normalized);
    let grammar = match name {
        "c++" => "cpp",
        "c#" => "csharp",
        "f#" => "fsharp",
        "golang" => "go",
        "python3" | "py3" | "python2" | "py2" | "starlark" | "bazel" | "bzl" => "python",
        "objective-c" | "obj-c" | "objective-c++" | "objectivec++" | "obj-c++" | "objc++" => "objectivec",
        "h++" | "cuda" | "cuda-cpp" | "cu" => "cpp",
        "shell-script" => "shell",
        "cperl" => "perl",
        "rscript" => "r",
        "osascript" => "applescript",
        "ahk" => "autohotkey",
        "pandoc" => "markdown",
        "jsonc" => "json5",
        "jruby" | "macruby" | "rbx" => "ruby",
        "viml" | "vimscript" | "nvim" => "vim",
        "jsonl" | "ndjson" => "json",
        "pwsh" | "posh" => "powershell",
        "console" | "bash-session" => "shell-session",
        "objective-cpp" => "objectivec",
        "dockercompose" => "yaml",
        "jenkinsfile" => "groovy",
        "wat" => "wasm",
        "django-html" => "django",
        "go.mod" => "go-mod",
        "terraform" => "hcl",
        "make" | "mak" => "makefile",
        "containerfile" => "docker",
        "patch" => "diff",
        "dlang" => "d",
        "pot" | "potx" => "po",
        "kql" => "kusto",
        "cql" => "cypher",
        "mmd" => "mermaid",
        "closure-templates" => "soy",
        "git-ignore" => "ignore",
        "html+django" | "html+jinja" | "htmldjango" => "django",
        "postgresql" | "postgres" | "mysql" | "mariadb" | "sqlite" | "psql" => "sql",
        "jade" => "pug",
        "tsql" | "t-sql" | "plpgsql" | "sqlite3" => "sql",
        "jinja" => "jinja2",
        "astro" => "html",
        "postcss" => "css",
        "dotenv" => "properties",
        "node" | "nodejs" | "node.js" => "javascript",
        "javascriptreact" | "react" => "jsx",
        "typescriptreact" => "tsx",
        "shellscript" => "shell",
        "vue" | "svelte" | "xhtml" => "html",
        "vb.net" | "vb .net" | "visual basic" | "visualbasic" => "vbnet",
        "coffee-script" => "coffeescript",
        "live-script" => "livescript",
        "htmlbars" => "handlebars",
        "apache" => "apacheconf",
        "dosini" | "cfg" => "ini",
        "aconf" => "apacheconf",
        "bsdmake" | "mf" => "makefile",
        "udiff" => "diff",
        "jproperties" => "properties",
        "f90" => "fortran",
        "pycon" | "ipython" | "ipython3" => "python",
        "systemverilog" => "verilog",
        "php3" | "php4" | "php5" => "php",
        "delphi" => "pascal",
        "pas" => "pascal",
        "ada95" | "ada2005" => "ada",
        "nimrod" => "nim",
        "mdx" => "markdown",
        "rst" | "restructuredtext" => "rest",
        "mma" => "mathematica",
        "nixos" => "nix",
        "graphviz" => "dot",
        "octave" => "matlab",
        "asm" | "assembly" => "nasm",
        "arm" => "armasm",
        "as" | "as3" | "actionscript3" => "actionscript",
        "bf" => "brainfuck",
        "cmake.in" => "cmake",
        "cson" | "iced" => "coffeescript",
        "cr" => "crystal",
        "dpr" => "pascal",
        "excel" => "xls",
        "f95" => "fortran",
        "dos" | "batchfile" | "dosbatch" | "winbatch" => "bat",
        "desktop" => "systemd",
        "html.hbs" | "html.handlebars" => "handlebars",
        "hx" => "haxe",
        "https" => "http",
        "i7" => "inform7",
        "mkd" | "mkdown" => "markdown",
        "nginxconf" => "nginx",
        "odinlang" | "odin-lang" => "odin",
        "pgsql" => "sql",
        "pde" => "processing",
        "pb" | "pbi" => "purebasic",
        "gyp" | "python-repl" | "python-console" | "sage" => "python",
        "qt" | "qbs" => "qml",
        "podspec" | "thor" | "irb" => "ruby",
        "scm" => "scheme",
        "stanfuncs" => "stan",
        "ado" => "stata",
        "tk" => "tcl",
        "xpath" | "xq" | "xqm" | "xqy" | "xql" => "xquery",
        "wsdl" => "xml",
        "au3" | "autoit3" | "autoitscript" => "autoit",
        "geojson" | "topojson" | "sarif" => "json",
        "conf" => "ini",
        "rhtml" | "html+erb" | "html+ruby" => "erb",
        "html+razor" => "razor",
        "envrc" => "shell",
        "squeak" => "smalltalk",
        "splus" => "r",
        "regexp" => "regex",
        "webassembly" | "wast" => "wasm",
        "wikitext" | "mediawiki" => "wiki",
        "opentofu" => "hcl",
        "vtl" => "velocity",
        "vlang" => "v",
        "editor-config" => "editorconfig",
        "q#" => "qsharp",
        "zeek" => "bro",
        "less-css" => "less",
        "cake" | "cakescript" => "csharp",
        "dfm" | "freepascal" | "lazarus" | "lpr" | "lfm" => "pascal",
        "ps" => "powershell",
        "jsp" => "java",
        "st" => "smalltalk",
        "reasonml" | "re" => "reason",
        "pp" => "puppet",
        "k" | "kdb" => "q",
        "bind" | "zone" => "dns-zone",
        "nc" => "gcode",
        "xjb" | "wsf" => "xml",
        "ls" => "livescript",
        "do" => "stata",
        "craftcms" => "twig",
        "julia-repl" | "jldoctest" => "julia",
        "x86asm" => "nasm",
        "gd" => "gdscript",
        "fif" => "fift",
        "mawk" | "nawk" => "awk",
        "chai" => "chaiscript",
        "nsi" | "nsh" => "nsis",
        "vapi" => "vala",
        label => label,
    };
    SUPPORTED.binary_search(&grammar).ok()?;
    if grammar == name {
        return Some(normalized);
    }
    Some(if label.is_some() { format!("diff-{grammar}") } else { grammar.to_owned() })
}

fn rows(reply: &[u8], code: &str) -> Option<impl ExactSizeIterator<Item = Option<Span>>> {
    let (rows, []) = reply.as_chunks::<12>() else { return None };
    if reply.len() > MAXIMUM_REPLY_BYTES || code.len() > MAXIMUM_CODE_BYTES {
        return None;
    }
    let word = |row: &[u8; 12], place: usize| u32::from_le_bytes([row[place], row[place + 1], row[place + 2], row[place + 3]]);
    Some(rows.iter().map(move |row| {
        let (start, length) = (word(row, 0) as usize, word(row, 4) as usize);
        Some(Span { range: start..start.checked_add(length)?, kind: TokenKind::from_raw(word(row, 8))? })
    }))
}

pub fn check_reply(reply: &[u8], code: &str) -> bool {
    let Some(spans) = rows(reply, code) else { return false };
    are_valid_ranges(code, spans.map(|span| span.map_or(0..0, |span| span.range)))
}

pub fn check_counted_reply(input: &[u8]) -> bool {
    let Some((count, rest)) = input.split_first_chunk() else { return false };
    let Some((code, reply)) = rest.split_at_checked(u32::from_le_bytes(*count) as usize) else { return false };
    str::from_utf8(code).is_ok_and(|code| check_reply(reply, code))
}

pub fn decode(reply: &[u8], code: &str) -> Option<Vec<Span>> {
    let spans: Vec<Span> = rows(reply, code)?.collect::<Option<_>>()?;
    are_valid_ranges(code, spans.iter().map(|span| span.range.clone())).then_some(spans)
}

pub fn are_valid_ranges(code: &str, ranges: impl ExactSizeIterator<Item = Range<usize>>) -> bool {
    if ranges.len() > MAXIMUM_SPANS {
        return false;
    }
    let ascii = code.is_ascii();
    let mut characters = code.chars();
    let mut reached = 0;
    let mut reach = |end: usize| {
        if ascii {
            return end <= code.len();
        }
        while reached < end {
            let Some(character) = characters.next() else { return false };
            reached += character.len_utf16();
        }
        reached == end
    };
    let mut previous = 0;
    ranges.into_iter().all(|range| {
        let is_valid = range.start >= previous && range.start < range.end && reach(range.start) && reach(range.end);
        previous = range.end;
        is_valid
    })
}
