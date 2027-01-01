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
    ] {
        let expected = spans(canonical, code);
        assert!(expected.as_ref().is_some_and(|spans| !spans.is_empty()), "{canonical}");
        for label in labels {
            assert_eq!(normalized_language(label).as_deref(), Some(canonical), "{label}");
            assert_eq!(spans(label, code), expected, "{label}");
        }
    }
    for label in ["objective", "plaintext", "text", "constructor", "diff-unknown"] {
        assert_eq!(normalized_language(label), None, "{label}");
    }
}
