mod support;

use code_highlight::{Span, Tokenizer, decode, normalized_language};

#[test]
fn common_labels_use_the_syntax_of_their_language() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let mut spans = |language: &str, code: &str| -> Option<Vec<Span>> { decode(&tokenizer.tokenize(language, code)?, code) };
    for (labels, canonical, code) in [
        (&["objective-c", "Obj-C", "objective-c++", "obj-c++", "objc++"][..], "objectivec", "@interface A : NSObject\n@end\n"),
        (&["h++"], "cpp", "class A { int b = 1; };\n"),
        (&["shell-script"], "shell", "echo \"$USER\"\n"),
        (&["cperl"], "perl", "my $a = 'b';\n"),
        (&["Rscript"], "r", "a <- function(b) b + 1\n"),
        (&["osascript"], "applescript", "tell application \"Finder\"\nend tell\n"),
        (&["ahk"], "autohotkey", "a::Send b\n"),
        (&["pandoc"], "markdown", "# a\n"),
        (&["jsonc"], "json5", "// note\n{\"a\": 1,}\n"),
        (&["jruby", "macruby", "rbx"], "ruby", "def a\n  'b'\nend\n"),
        (&["viml", "vimscript", "nvim"], "vim", "let a = 1\n\" c\n"),
        (&["jsonl", "ndjson"], "json", "{\"a\": 1}\n{\"a\": 2}\n"),
        (&["pwsh", "posh"], "powershell", "$a = Get-Item \"b\"\n"),
        (&["console"], "shell-session", "$ echo \"a\"\na\n"),
        (&["objective-cpp"], "objectivec", "@interface A : NSObject\n@end\n"),
        (&["dockercompose"], "yaml", "a: b\n"),
        (&["Jenkinsfile"], "groovy", "def a = 'b'\n"),
        (&["wat"], "wasm", "(module (func))\n"),
        (&["django-html"], "django", "{% if a %}b{% endif %}\n"),
        (&["go.mod"], "go-mod", "module a\n"),
        (&["terraform"], "hcl", "resource \"a\" \"b\" {\n  c = 1\n}\n"),
        (&["make", "mak"], "makefile", "all: a\n\techo $(B)\n"),
        (&["containerfile"], "docker", "FROM a\nRUN b\n"),
        (&["patch"], "diff", "-a\n+b\n"),
        (&["dlang"], "d", "void main() { int a = 1; }\n"),
        (&["pot"], "po", "msgid \"a\"\nmsgstr \"b\"\n"),
        (&["git-ignore"], "ignore", "*.log\n# a\n"),
        (&["html+django", "html+jinja", "htmldjango"], "django", "{% if a %}b{% endif %}\n"),
        (&["postgresql", "postgres", "mysql", "MariaDB", "sqlite", "psql"], "sql", "SELECT 'a' FROM b;\n"),
        (&["jade"], "pug", "div.a\n  p= b\n"),
        (&["tsql", "T-SQL", "plpgsql", "sqlite3"], "sql", "SELECT 'a' FROM b;\n"),
        (&["jinja"], "jinja2", "{% if a %}b{% endif %}\n"),
        (&["astro"], "html", "<a b=\"c\">d</a>\n"),
        (&["postcss"], "css", "a { b: c; }\n"),
        (&["dotenv"], "properties", "a=b\n# c\n"),
        (&["python2", "py2", "starlark", "bazel", "bzl"], "python", "def a(b):\n    return 'c'\n"),
        (&["node", "nodejs", "Node.js"], "javascript", "const a = require('b');\n"),
        (&["javascriptreact"], "jsx", "# file: App.jsx (L1-L1)\nconst app = <App />;\n"),
        (&["typescriptreact"], "tsx", "# file: App.tsx (L1-L1)\nconst app: JSX.Element = <App />;\n"),
        (&["shellscript"], "shell", "# file: greet.sh (L1-L1)\necho \"$USER\"\n"),
        (&["Vue", "svelte", "xhtml"], "html", "<a b=\"c\">d</a>\n"),
        (&["vb.net", "VB .NET", "Visual Basic"], "vbnet", "Dim a As String = \"b\"\n"),
        (&["coffee-script"], "coffeescript", "a = (b) -> b\n"),
        (&["live-script"], "livescript", "a = -> 1\n"),
        (&["htmlbars"], "handlebars", "{{a}}\n"),
        (&["apache"], "apacheconf", "ServerName a\n"),
        (&["dosini"], "ini", "[a]\nb=c\n"),
        (&["aconf"], "apacheconf", "ServerName a\n"),
        (&["bsdmake", "mf"], "makefile", "all: a\n\techo $(B)\n"),
        (&["udiff"], "diff", "-a\n+b\n"),
        (&["jproperties"], "properties", "a=b\n# c\n"),
        (&["f90"], "fortran", "program a\nend program a\n"),
        (&["pycon", "ipython", "ipython3"], "python", "def a(b):\n    return 'c'\n"),
        (&["systemverilog"], "verilog", "module a;\nendmodule\n"),
        (&["php3", "php4", "php5"], "php", "<?php echo 'a'; ?>\n"),
        (&["delphi"], "pascal", "begin\nend.\n"),
        (&["pas"], "pascal", "begin\nend.\n"),
        (&["ada95", "ada2005"], "ada", "procedure A is\nbegin\n   null;\nend A;\n"),
        (&["nimrod"], "nim", "proc a(b: int): int =\n  return b\n"),
        (&["cuda"], "cpp", "class A { int b = 1; };\n"),
        (&["cuda-cpp"], "cpp", "# file: add.cu (L1-L1)\n__global__ void add(int *x) { x[threadIdx.x] += 1; }\n"),
        (&["mdx"], "markdown", "# a\n"),
        (&["rst", "reStructuredText"], "rest", ".. note:: a\n\nb *c*\n"),
        (&["mma"], "mathematica", "a[x_] := Module[{b}, b]\n"),
        (&["nixos"], "nix", "{ a = 1; }\n"),
        (&["graphviz"], "dot", "digraph a { b -> c }\n"),
        (&["octave"], "matlab", "a = [1 2 3];\nb = a';\n% c\n"),
        (&["bash-session"], "shell-session", "$ echo \"a\"\na\n"),
        (&["asm", "assembly"], "nasm", "mov eax, 1 ; c\n"),
        (&["arm"], "armasm", "mov r0, #1\n"),
        (&["as", "as3", "actionscript3"], "actionscript", "var a:String = \"b\";\n"),
        (&["bf"], "brainfuck", "++[>+<-].\n"),
        (&["cmake.in"], "cmake", "set(A \"b\")\n"),
        (&["cson", "iced"], "coffeescript", "a: 'b'\n"),
        (&["cr"], "crystal", "def a\n  \"b\"\nend\n"),
        (&["dpr"], "pascal", "begin\nend.\n"),
        (&["excel"], "xls", "=SUM(A1:B2)\n"),
        (&["f95"], "fortran", "program a\nend program a\n"),
        (&["dos", "batchfile", "dosbatch", "winbatch"], "bat", "@echo off\nset A=1\n"),
        (&["desktop"], "systemd", "[Desktop Entry]\nName=a\n"),
        (&["html.hbs", "html.handlebars"], "handlebars", "{{a}}\n"),
        (&["hx"], "haxe", "class A { var b = \"c\"; }\n"),
        (&["https"], "http", "GET / HTTP/1.1\nHost: a\n"),
        (&["i7"], "inform7", "The Lab is a room. \"a\"\n"),
        (&["mkd", "mkdown"], "markdown", "# a\n"),
        (&["nginxconf"], "nginx", "server { listen 80; }\n"),
        (&["odinlang", "odin-lang"], "odin", "main :: proc() { a := \"b\" }\n"),
        (&["pgsql"], "sql", "SELECT 'a' FROM b;\n"),
        (&["pde"], "processing", "void setup() { size(1, 1); }\n"),
        (&["pb", "pbi"], "purebasic", "If a = 1 : EndIf\n"),
        (&["gyp", "python-repl"], "python", "def a(b):\n    return 'c'\n"),
        (&["qt"], "qml", "Item { width: 1 }\n"),
        (&["podspec", "thor", "irb"], "ruby", "def a\n  'b'\nend\n"),
        (&["scm"], "scheme", "(define a \"b\")\n"),
        (&["stanfuncs"], "stan", "data { int a; }\n"),
        (&["ado"], "stata", "program define a\n  display \"b\"\nend\n"),
        (&["tk"], "tcl", "set a \"b\"\n"),
        (&["xpath", "xq", "xqm"], "xquery", "for $a in //b return $a\n"),
        (&["wsdl"], "xml", "<a b=\"c\">d</a>\n"),
        (&["au3", "autoit3", "autoitscript"], "autoit", "Local $a = \"b\"\n"),
        (&["geojson", "topojson", "sarif"], "json", "{\"a\": 1}\n"),
        (&["conf"], "ini", "[a]\nb=c\n"),
        (&["rhtml", "html+erb", "html+ruby"], "erb", "<a><%= b %></a>\n"),
        (&["html+razor"], "razor", "@if (a) { <b>c</b> }\n"),
        (&["envrc"], "shell", "echo \"$USER\"\n"),
        (&["squeak"], "smalltalk", "a := 'b'.\n"),
        (&["splus"], "r", "a <- function(b) b + 1\n"),
        (&["regexp"], "regex", "^a+(b|c)$\n"),
        (&["webassembly", "wast"], "wasm", "(module (func))\n"),
        (&["wikitext", "mediawiki"], "wiki", "== a ==\n'''b'''\n"),
        (&["opentofu"], "hcl", "a = \"b\"\n"),
        (&["vtl"], "velocity", "#set($a = \"b\")\n"),
        (&["vlang"], "v", "fn main() { a := 'b' }\n"),
        (&["editor-config"], "editorconfig", "[*]\nindent_size = 2\n"),
        (&["q#"], "qsharp", "operation A() : Unit { let b = 1; }\n"),
        (&["zeek"], "bro", "event zeek_init() { print \"a\"; }\n"),
        (&["less-css"], "less", "@a: 1;\nb { c: @a; }\n"),
        (&["cake", "cakescript"], "csharp", "var a = \"b\";\n"),
        (&["react"], "jsx", "const title = <h1>🌍</h1>;\n"),
        (&["cfg"], "ini", "[editor]\nfont = Mono\n"),
        (&["cu"], "cpp", "__global__ void add(int *a) { a[0]++; }\n"),
        (&["gd"], "gdscript", "func _ready():\n    print(\"🌍\")\n"),
        (&["fif"], "fift", "1 2 + .\n"),
        (&["mawk", "nawk"], "awk", "BEGIN { print 42 }\n"),
        (&["chai"], "chaiscript", "var x = 42;\n"),
        (&["nsi", "nsh"], "nsis", "Section\n  DetailPrint \"Hello\"\nSectionEnd\n"),
        (&["objectivec++"], "objectivec", "NSString *s = @\"🌍\";\n"),
        (&["python-console", "sage"], "python", "print('🌍', 42)\n"),
        (&["qbs"], "qml", "Project { name: \"Demo\" }\n"),
        (&["vapi"], "vala", "public class Demo : Object {}\n"),
        (&["visualbasic"], "vbnet", "Dim answer As Integer = 42\n"),
        (&["xqy", "xql"], "xquery", "for $x in (1, 2) return $x\n"),
        (&["kql", "KQL"], "kusto", "StormEvents | where InjuriesDirect > 0 | take 10\n"),
        (&["cql"], "cypher", "MATCH (p:Person) RETURN p.name LIMIT 10\n"),
        (&["mmd"], "mermaid", "graph TD\n  A --> B\n"),
        (&["potx"], "po", "msgid \"Hello\"\nmsgstr \"Bonjour\"\n"),
        (&["closure-templates"], "soy", "{namespace demo}\n{template .hello}Hello{/template}\n"),
    ] {
        let expected = spans(canonical, code);
        assert!(expected.as_ref().is_some_and(|spans| !spans.is_empty()), "{canonical}");
        for label in labels {
            assert_eq!(normalized_language(label).as_deref(), Some(canonical), "{label}");
            assert_eq!(spans(label, code), expected, "{label}");
        }
    }
    assert_eq!(normalized_language("Diff-React").as_deref(), Some("diff-jsx"));
    assert_eq!(normalized_language("Diff-KQL").as_deref(), Some("diff-kusto"));
    assert_eq!(normalized_language("diff-diff-kql"), None);
    assert_eq!(normalized_language("kqlx"), None);
    for label in ["objective", "plaintext", "text", "constructor", "diff-unknown", "reactive", "diff-diff-react"] {
        assert_eq!(normalized_language(label), None, "{label}");
    }
}

#[test]
fn highlight_js_labels_of_pascal_powershell_java_and_others_use_the_syntax_of_their_language() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let mut spans = |language: &str, code: &str| -> Option<Vec<Span>> { decode(&tokenizer.tokenize(language, code)?, code) };
    for (labels, canonical, code) in [
        (&["dfm", "freepascal", "lazarus", "lpr", "lfm"][..], "pascal", "begin\nend.\n"),
        (&["ps"], "powershell", "$a = Get-Item \"b\"\n"),
        (&["jsp"], "java", "class A { String b = \"c\"; }\n"),
        (&["st"], "smalltalk", "a := 'b'.\n"),
        (&["reasonml", "re"], "reason", "let a = \"b\";\n"),
        (&["pp"], "puppet", "class a { file { 'b': ensure => present } }\n"),
        (&["k", "kdb"], "q", "a:1 2 3\n"),
        (&["bind", "zone"], "dns-zone", "a IN A 127.0.0.1\n"),
        (&["nc"], "gcode", "G1 X1 Y2\n"),
        (&["xjb", "wsf"], "xml", "<a b=\"c\">d</a>\n"),
        (&["ls"], "livescript", "a = -> 1\n"),
        (&["do"], "stata", "program define a\n  display \"b\"\nend\n"),
        (&["craftcms"], "twig", "{% if a %}b{% endif %}\n"),
        (&["julia-repl", "jldoctest"], "julia", "a = \"b\"\n"),
        (&["x86asm"], "nasm", "mov eax, 1 ; c\n"),
    ] {
        let expected = spans(canonical, code);
        assert!(expected.as_ref().is_some_and(|spans| !spans.is_empty()), "{canonical}");
        for label in labels {
            assert_eq!(normalized_language(label).as_deref(), Some(canonical), "{label}");
            assert_eq!(spans(label, code), expected, "{label}");
        }
    }
}
