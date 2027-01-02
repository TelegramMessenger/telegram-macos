use crate::formula::{Brackets, Delimiter, DelimiterSize, FontStyle, Kind, LineStyle, Mark};

#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Command {
    Alias(&'static str),
    Sign(Kind, char),
    Operator { name: &'static str, limits: bool },
    Space(i8),
    Length { in_braces: bool },
    Rule,
    Style(LineStyle),
    Font { style: FontStyle, keeps_spaces: bool },
    FontDeclaration(FontStyle),
    Size(u16),
    InlineMath,
    Emphasis,
    TextBox,
    FramedColor,
    Class(Kind),
    Strut,
    Accent(Mark),
    Colored,
    Described,
    Fraction(Option<LineStyle>),
    ContinuedFraction,
    Binomial,
    Over { has_rule: bool, brackets: Brackets },
    Bra,
    Ket,
    BraKet,
    OperatorName { limits: bool },
    MathOperator,
    ProbabilityLimit,
    LimitWithLine { above: bool },
    Root,
    Left,
    Right,
    Sized { size: DelimiterSize, closes: bool },
    Overline,
    Underline,
    Boxed,
    Brace { is_above: bool },
    Phantom { has_width: bool, has_height: bool },
    Cross { rises: bool, falls: bool },
    Lap { left_halves: u8, is_text: bool },
    Smash,
    Middle,
    Tag,
    Label,
    NoNumber,
    SubStack,
    Begin,
    End,
    OverSet,
    UnderSet,
    Arrow { character: char, minimum: u16 },
    BinaryMod,
    ParenthesizedMod,
    Parenthesized,
    Not,
    Limits(bool),
    AllowBreak,
    LineBreak,
    CarriageReturn,
    PlainMatrix { is_parenthesized: bool },
}

#[rustfmt::skip]
const SIGNS: &[(Kind, &[(&str, char)])] = &[
    (Kind::Placeholder, &[
        ("square", '\u{25A1}'),
    ]),
    (Kind::Variable, &[
        ("alpha", '\u{3B1}'), ("beta", '\u{3B2}'), ("gamma", '\u{3B3}'), ("delta", '\u{3B4}'),
        ("varepsilon", '\u{3B5}'), ("zeta", '\u{3B6}'), ("eta", '\u{3B7}'), ("theta", '\u{3B8}'),
        ("iota", '\u{3B9}'), ("kappa", '\u{3BA}'), ("lambda", '\u{3BB}'), ("mu", '\u{3BC}'), ("nu", '\u{3BD}'),
        ("xi", '\u{3BE}'), ("omicron", '\u{3BF}'), ("pi", '\u{3C0}'), ("rho", '\u{3C1}'), ("varsigma", '\u{3C2}'),
        ("sigma", '\u{3C3}'), ("tau", '\u{3C4}'), ("upsilon", '\u{3C5}'), ("varphi", '\u{3C6}'), ("chi", '\u{3C7}'),
        ("psi", '\u{3C8}'), ("omega", '\u{3C9}'), ("Gamma", '\u{393}'), ("Delta", '\u{394}'), ("Theta", '\u{398}'),
        ("Lambda", '\u{39B}'), ("Xi", '\u{39E}'), ("Pi", '\u{3A0}'), ("Sigma", '\u{3A3}'), ("Upsilon", '\u{3A5}'),
        ("Phi", '\u{3A6}'), ("Psi", '\u{3A8}'), ("Omega", '\u{3A9}'),
    ]),
    (Kind::Open, &[
        ("lvert", '|'), ("lVert", '\u{2016}'), ("lceil", '\u{2308}'), ("lfloor", '\u{230A}'), ("langle", '\u{27E8}'),
        ("lgroup", '\u{27EE}'), ("{", '{'), ("lparen", '('), ("lbrack", '['),
        ("llbracket", '\u{27E6}'), ("ulcorner", '\u{231C}'), ("llcorner", '\u{231E}'),
    ]),
    (Kind::Close, &[
        ("rrbracket", '\u{27E7}'), ("urcorner", '\u{231D}'), ("lrcorner", '\u{231F}'),
        ("rvert", '|'), ("rVert", '\u{2016}'), ("rceil", '\u{2309}'), ("rfloor", '\u{230B}'), ("rangle", '\u{27E9}'),
        ("rgroup", '\u{27EF}'), ("}", '}'), ("rparen", ')'), ("rbrack", ']'),
    ]),
    (Kind::Relation, &[
        ("leftarrow", '\u{2190}'), ("uparrow", '\u{2191}'), ("rightarrow", '\u{2192}'), ("downarrow", '\u{2193}'),
        ("leftrightarrow", '\u{2194}'), ("updownarrow", '\u{2195}'), ("nwarrow", '\u{2196}'),
        ("nearrow", '\u{2197}'), ("searrow", '\u{2198}'), ("swarrow", '\u{2199}'), ("mapsto", '\u{21A6}'),
        ("Leftarrow", '\u{21D0}'), ("Uparrow", '\u{21D1}'), ("Rightarrow", '\u{21D2}'), ("Downarrow", '\u{21D3}'),
        ("Leftrightarrow", '\u{21D4}'), ("Updownarrow", '\u{21D5}'), ("longleftarrow", '\u{27F5}'),
        ("longrightarrow", '\u{27F6}'), ("longleftrightarrow", '\u{27F7}'), ("Longleftarrow", '\u{27F8}'),
        ("Longrightarrow", '\u{27F9}'), ("Longleftrightarrow", '\u{27FA}'), ("longmapsto", '\u{27FC}'),
        ("hookrightarrow", '\u{21AA}'), ("hookleftarrow", '\u{21A9}'), ("leq", '\u{2264}'), ("geq", '\u{2265}'),
        ("leqslant", '\u{2A7D}'), ("geqslant", '\u{2A7E}'), ("neq", '\u{2260}'), ("in", '\u{2208}'),
        ("notin", '\u{2209}'), ("ni", '\u{220B}'), ("propto", '\u{221D}'), ("mid", '\u{2223}'),
        ("parallel", '\u{2225}'), ("vcentcolon", '\u{2236}'), ("sim", '\u{223C}'), ("simeq", '\u{2243}'), ("cong", '\u{2245}'),
        ("approx", '\u{2248}'), ("asymp", '\u{224D}'), ("doteq", '\u{2250}'), ("equiv", '\u{2261}'),
        ("gg", '\u{226B}'), ("ll", '\u{226A}'), ("prec", '\u{227A}'), ("succ", '\u{227B}'), ("preceq", '\u{2AAF}'),
        ("succeq", '\u{2AB0}'), ("subset", '\u{2282}'), ("supset", '\u{2283}'), ("subseteq", '\u{2286}'),
        ("supseteq", '\u{2287}'), ("sqsubset", '\u{228F}'), ("sqsupset", '\u{2290}'), ("sqsubseteq", '\u{2291}'),
        ("sqsupseteq", '\u{2292}'), ("models", '\u{22A7}'), ("vdash", '\u{22A2}'), ("dashv", '\u{22A3}'),
        ("bowtie", '\u{22C8}'), ("lt", '<'), ("gt", '>'), ("perp", '\u{27C2}'), ("implies", '\u{27F9}'),
        ("therefore", '\u{2234}'), ("because", '\u{2235}'), ("nless", '\u{226E}'), ("ngtr", '\u{226F}'),
        ("nleq", '\u{2270}'), ("ngeq", '\u{2271}'), ("nleqslant", '\u{2A87}'), ("ngeqslant", '\u{2A88}'),
        ("lneq", '\u{2A87}'), ("gneq", '\u{2A88}'), ("lneqq", '\u{2268}'), ("gneqq", '\u{2269}'),
        ("lnsim", '\u{22E6}'), ("gnsim", '\u{22E7}'), ("lnapprox", '\u{2A89}'), ("gnapprox", '\u{2A8A}'),
        ("nprec", '\u{2280}'), ("nsucc", '\u{2281}'), ("npreceq", '\u{22E0}'), ("nsucceq", '\u{22E1}'),
        ("precneqq", '\u{2AB5}'), ("succneqq", '\u{2AB6}'), ("precnsim", '\u{22E8}'), ("succnsim", '\u{22E9}'),
        ("precnapprox", '\u{2AB9}'), ("succnapprox", '\u{2ABA}'), ("nsim", '\u{2241}'), ("ncong", '\u{2247}'),
        ("nmid", '\u{2224}'), ("nshortmid", '\u{2224}'), ("nparallel", '\u{2226}'), ("nshortparallel", '\u{2226}'),
        ("nsubseteq", '\u{2288}'), ("nsupseteq", '\u{2289}'), ("subsetneq", '\u{228A}'), ("supsetneq", '\u{228B}'),
        ("subsetneqq", '\u{2ACB}'), ("supsetneqq", '\u{2ACC}'), ("varsubsetneq", '\u{228A}'),
        ("varsupsetneq", '\u{228B}'), ("varsubsetneqq", '\u{2ACB}'), ("varsupsetneqq", '\u{2ACC}'),
        ("notni", '\u{220C}'), ("nni", '\u{220C}'), ("ntriangleleft", '\u{22EA}'), ("ntriangleright", '\u{22EB}'),
        ("ntrianglelefteq", '\u{22EC}'), ("ntrianglerighteq", '\u{22ED}'), ("nvdash", '\u{22AC}'),
        ("nvDash", '\u{22AD}'), ("nVdash", '\u{22AE}'), ("nVDash", '\u{22AF}'), ("nsqsubseteq", '\u{22E2}'),
        ("nsqsupseteq", '\u{22E3}'), ("lesssim", '\u{2272}'), ("gtrsim", '\u{2273}'), ("lessapprox", '\u{2A85}'),
        ("gtrapprox", '\u{2A86}'), ("approxeq", '\u{224A}'), ("rightleftharpoons", '\u{21CC}'),
        ("leftrightharpoons", '\u{21CB}'), ("rightharpoonup", '\u{21C0}'), ("rightharpoondown", '\u{21C1}'),
        ("leftharpoonup", '\u{21BC}'), ("leftharpoondown", '\u{21BD}'), ("twoheadrightarrow", '\u{21A0}'),
        ("twoheadleftarrow", '\u{219E}'), ("rightarrowtail", '\u{21A3}'), ("leftarrowtail", '\u{21A2}'),
        ("rightsquigarrow", '\u{21DD}'), ("leftrightsquigarrow", '\u{21AD}'), ("leftleftarrows", '\u{21C7}'),
        ("rightrightarrows", '\u{21C9}'), ("upuparrows", '\u{21C8}'), ("downdownarrows", '\u{21CA}'),
        ("leftrightarrows", '\u{21C6}'), ("rightleftarrows", '\u{21C4}'), ("upharpoonright", '\u{21BE}'),
        ("upharpoonleft", '\u{21BF}'), ("downharpoonright", '\u{21C2}'), ("downharpoonleft", '\u{21C3}'),
        ("circlearrowleft", '\u{21BA}'), ("circlearrowright", '\u{21BB}'), ("curvearrowleft", '\u{21B6}'),
        ("curvearrowright", '\u{21B7}'), ("looparrowleft", '\u{21AB}'), ("looparrowright", '\u{21AC}'),
        ("Lsh", '\u{21B0}'), ("Rsh", '\u{21B1}'), ("Lleftarrow", '\u{21DA}'), ("Rrightarrow", '\u{21DB}'),
        ("multimap", '\u{22B8}'), ("nleftarrow", '\u{219A}'), ("nrightarrow", '\u{219B}'),
        ("nLeftarrow", '\u{21CD}'), ("nRightarrow", '\u{21CF}'), ("nleftrightarrow", '\u{21AE}'),
        ("nLeftrightarrow", '\u{21CE}'), ("vDash", '\u{22A8}'), ("Vdash", '\u{22A9}'), ("Vvdash", '\u{22AA}'),
        ("smile", '\u{2323}'), ("frown", '\u{2322}'), ("triangleq", '\u{225C}'), ("coloneqq", '\u{2254}'),
        ("And", '&'), ("nleqq", '\u{2270}'), ("ngeqq", '\u{2271}'), ("lvertneqq", '\u{2268}'), ("gvertneqq", '\u{2269}'),
        ("eqqcolon", '\u{2255}'), ("lll", '\u{22D8}'), ("ggg", '\u{22D9}'), ("leqq", '\u{2266}'),
        ("geqq", '\u{2267}'), ("Subset", '\u{22D0}'), ("Supset", '\u{22D1}'), ("backsim", '\u{223D}'),
        ("backsimeq", '\u{22CD}'), ("eqsim", '\u{2242}'), ("precsim", '\u{227E}'), ("succsim", '\u{227F}'),
        ("preccurlyeq", '\u{227C}'), ("succcurlyeq", '\u{227D}'), ("gtrless", '\u{2277}'), ("lessgtr", '\u{2276}'),
        ("between", '\u{226C}'), ("eqcirc", '\u{2256}'), ("circeq", '\u{2257}'), ("risingdotseq", '\u{2253}'),
        ("fallingdotseq", '\u{2252}'), ("doteqdot", '\u{2251}'), ("bumpeq", '\u{224F}'), ("Bumpeq", '\u{224E}'),
        ("nsubset", '\u{2284}'), ("nsupset", '\u{2285}'), ("dblcolon", '\u{2237}'), ("coloneq", '\u{2254}'),
        ("eqcolon", '\u{2255}'), ("mapsfrom", '\u{21A4}'), ("lessdot", '\u{22D6}'), ("gtrdot", '\u{22D7}'),
        ("lesseqgtr", '\u{22DA}'), ("gtreqless", '\u{22DB}'), ("lesseqqgtr", '\u{2A8B}'),
        ("gtreqqless", '\u{2A8C}'), ("eqslantless", '\u{2A95}'), ("eqslantgtr", '\u{2A96}'),
        ("curlyeqprec", '\u{22DE}'), ("curlyeqsucc", '\u{22DF}'), ("blacktriangleleft", '\u{25C0}'),
        ("blacktriangleright", '\u{25B6}'), ("imageof", '\u{22B7}'), ("origof", '\u{22B6}'),
    ]),
    (Kind::BinaryOperator, &[
        ("times", '\u{D7}'), ("div", '\u{F7}'), ("pm", '\u{B1}'), ("dagger", '\u{2020}'), ("ddagger", '\u{2021}'),
        ("mp", '\u{2213}'), ("setminus", '\u{2216}'), ("ast", '\u{2217}'), ("circ", '\u{2218}'),
        ("bullet", '\u{2219}'), ("wedge", '\u{2227}'), ("vee", '\u{2228}'), ("cap", '\u{2229}'), ("cup", '\u{222A}'),
        ("wr", '\u{2240}'), ("uplus", '\u{228E}'), ("sqcap", '\u{2293}'), ("sqcup", '\u{2294}'),
        ("oplus", '\u{2295}'), ("ominus", '\u{2296}'), ("otimes", '\u{2297}'), ("oslash", '\u{2298}'),
        ("odot", '\u{2299}'), ("star", '\u{22C6}'), ("cdot", '\u{22C5}'), ("diamond", '\u{22C4}'),
        ("amalg", '\u{2A3F}'), ("ltimes", '\u{22C9}'), ("rtimes", '\u{22CA}'), ("circledast", '\u{229B}'),
        ("circledcirc", '\u{229A}'), ("circleddash", '\u{229D}'), ("boxdot", '\u{22A1}'), ("boxminus", '\u{229F}'),
        ("boxplus", '\u{229E}'), ("boxtimes", '\u{22A0}'), ("divideontimes", '\u{22C7}'), ("dotplus", '\u{2214}'),
        ("lhd", '\u{22B2}'), ("rhd", '\u{22B3}'), ("Dagger", '\u{2021}'), ("unlhd", '\u{22B4}'), ("unrhd", '\u{22B5}'),
        ("intercal", '\u{22BA}'), ("barwedge", '\u{22BC}'), ("veebar", '\u{22BB}'), ("curlywedge", '\u{22CF}'),
        ("curlyvee", '\u{22CE}'), ("doublebarwedge", '\u{2A5E}'), ("centerdot", '\u{22C5}'), ("bigcirc", '\u{25EF}'),
        ("bigtriangleup", '\u{25B3}'), ("bigtriangledown", '\u{25BD}'), ("triangleleft", '\u{25C1}'),
        ("triangleright", '\u{25B7}'), ("leftthreetimes", '\u{22CB}'), ("rightthreetimes", '\u{22CC}'),
        ("Cap", '\u{22D2}'), ("Cup", '\u{22D3}'),
    ]),
    (Kind::Punctuation, &[
        ("colon", ':'), ("cdotp", '\u{B7}'), ("ldotp", '.'),
    ]),
    (Kind::Ordinary, &[
        ("epsilon", '\u{1D716}'), ("vartheta", '\u{1D717}'), ("phi", '\u{1D719}'), ("varrho", '\u{1D71A}'),
        ("varpi", '\u{1D71B}'), ("varkappa", '\u{3F0}'), ("$", '$'), ("&", '&'), ("#", '#'), ("%", '%'), ("_", '_'),
        (" ", ' '), ("backslash", '\\'), ("degree", '\u{B0}'), ("neg", '\u{AC}'), ("angstrom", '\u{C5}'),
        ("aa", '\u{E5}'), ("ae", '\u{E6}'), ("o", '\u{F8}'), ("oe", '\u{153}'), ("ss", '\u{DF}'), ("cc", '\u{E7}'),
        ("CC", '\u{C7}'), ("O", '\u{D8}'), ("AE", '\u{C6}'), ("OE", '\u{152}'), ("|", '\u{2016}'), ("vert", '|'),
        ("ldots", '\u{2026}'), ("prime", '\u{2032}'), ("hbar", '\u{210F}'), ("lbar", '\u{19B}'), ("Im", '\u{2111}'),
        ("ell", '\u{2113}'), ("wp", '\u{2118}'), ("Re", '\u{211C}'), ("mho", '\u{2127}'), ("aleph", '\u{2135}'),
        ("beth", '\u{2136}'), ("gimel", '\u{2137}'), ("daleth", '\u{2138}'), ("forall", '\u{2200}'),
        ("exists", '\u{2203}'), ("nexists", '\u{2204}'), ("emptyset", '\u{2205}'), ("varnothing", '\u{2205}'),
        ("nabla", '\u{2207}'), ("infty", '\u{221E}'), ("angle", '\u{2220}'), ("measuredangle", '\u{2221}'),
        ("top", '\u{22A4}'), ("bot", '\u{22A5}'), ("vdots", '\u{22EE}'), ("cdots", '\u{22EF}'),
        ("ddots", '\u{22F1}'), ("triangle", '\u{25B3}'), ("Box", '\u{25A1}'), ("imath", '\u{1D6A4}'),
        ("jmath", '\u{1D6A5}'), ("upquote", '\u{27}'), ("partial", '\u{1D715}'), ("blacksquare", '\u{25A0}'),
        ("sphericalangle", '\u{2222}'), ("complement", '\u{2201}'), ("eth", '\u{F0}'), ("lozenge", '\u{25CA}'),
        ("triangledown", '\u{25BD}'), ("blacktriangle", '\u{25B2}'), ("blacktriangledown", '\u{25BC}'),
        ("S", '\u{A7}'), ("P", '\u{B6}'), ("copyright", '\u{A9}'), ("pounds", '\u{A3}'), ("yen", '\u{A5}'),
        ("celsius", '\u{2103}'), ("ohm", '\u{2126}'), ("micro", '\u{B5}'), ("perthousand", '\u{2030}'),
        ("euro", '\u{20AC}'),
        ("backprime", '\u{2035}'), ("surd", '\u{221A}'), ("circledR", '\u{AE}'), ("Bbbk", '\u{1D55C}'),
        ("iddots", '\u{22F0}'), ("varGamma", '\u{1D6E4}'), ("varDelta", '\u{1D6E5}'), ("varTheta", '\u{1D6E9}'),
        ("varLambda", '\u{1D6EC}'), ("varXi", '\u{1D6EF}'), ("varPi", '\u{1D6F1}'), ("varSigma", '\u{1D6F4}'),
        ("varUpsilon", '\u{1D6F6}'), ("varPhi", '\u{1D6F7}'), ("varPsi", '\u{1D6F9}'), ("varOmega", '\u{1D6FA}'),
    ]),
];

#[rustfmt::skip]
const OPERATORS: &[(bool, &[(&str, &str)])] = &[
    (false, &[
        ("log", "log"), ("lg", "lg"), ("ln", "ln"), ("sin", "sin"), ("arcsin", "arcsin"), ("sinh", "sinh"),
        ("cos", "cos"), ("arccos", "arccos"), ("cosh", "cosh"), ("tan", "tan"), ("arctan", "arctan"),
        ("tanh", "tanh"), ("cot", "cot"), ("coth", "coth"), ("sec", "sec"), ("csc", "csc"), ("arccot", "arccot"),
        ("arcsec", "arcsec"), ("arccsc", "arccsc"), ("sech", "sech"), ("csch", "csch"), ("arcsinh", "arcsinh"),
        ("arccosh", "arccosh"), ("arctanh", "arctanh"), ("arccoth", "arccoth"), ("arcsech", "arcsech"),
        ("tg", "tg"), ("ctg", "ctg"), ("arctg", "arctg"), ("arcctg", "arcctg"), ("cotg", "cotg"), ("cosec", "cosec"),
        ("sh", "sh"), ("ch", "ch"), ("th", "th"), ("cth", "cth"),
        ("arccsch", "arccsch"), ("arg", "arg"), ("ker", "ker"), ("dim", "dim"), ("hom", "hom"), ("exp", "exp"),
        ("deg", "deg"), ("mod", "mod"), ("int", "\u{222B}"), ("iint", "\u{222C}"), ("iiint", "\u{222D}"),
        ("iiiint", "\u{2A0C}"), ("oint", "\u{222E}"), ("oiint", "\u{222F}"), ("oiiint", "\u{2230}"),
    ]),
    (true, &[
        ("lim", "lim"), ("limsup", "lim sup"), ("liminf", "lim inf"), ("max", "max"), ("min", "min"), ("sup", "sup"),
        ("argmin", "arg\u{2006}min"), ("argmax", "arg\u{2006}max"),
        ("injlim", "inj\u{2006}lim"), ("projlim", "proj\u{2006}lim"),
        ("inf", "inf"), ("det", "det"), ("Pr", "Pr"), ("gcd", "gcd"), ("prod", "\u{220F}"), ("coprod", "\u{2210}"),
        ("sum", "\u{2211}"), ("bigwedge", "\u{22C0}"), ("bigvee", "\u{22C1}"), ("bigcap", "\u{22C2}"),
        ("bigcup", "\u{22C3}"), ("bigodot", "\u{2A00}"), ("bigoplus", "\u{2A01}"), ("bigotimes", "\u{2A02}"),
        ("biguplus", "\u{2A04}"), ("bigsqcup", "\u{2A06}"),
    ]),
];

#[rustfmt::skip]
const ALIASES: &[(&str, &str)] = &[
    ("rarr", "rightarrow"), ("rArr", "Rightarrow"), ("Rarr", "Rightarrow"),
    ("larr", "leftarrow"), ("lArr", "Leftarrow"), ("Larr", "Leftarrow"),
    ("harr", "leftrightarrow"), ("lrarr", "leftrightarrow"), ("hArr", "Leftrightarrow"),
    ("Harr", "Leftrightarrow"), ("lrArr", "Leftrightarrow"), ("Lrarr", "Leftrightarrow"),
    ("uarr", "uparrow"), ("uArr", "Uparrow"), ("Uarr", "Uparrow"),
    ("darr", "downarrow"), ("dArr", "Downarrow"), ("Darr", "Downarrow"),
    ("plusmn", "pm"), ("sdot", "cdot"), ("bull", "bullet"),
    ("lang", "langle"), ("rang", "rangle"),
    ("real", "Re"), ("image", "Im"),
    ("infin", "infty"), ("alef", "aleph"), ("alefsym", "aleph"),
    ("ratio", "vcentcolon"), ("coloncolon", "dblcolon"),
    ("natnums", "N"), ("reals", "R"), ("Reals", "R"), ("cnums", "Complex"),
    ("isin", "in"), ("exist", "exists"), ("empty", "emptyset"), ("sub", "subset"), ("sube", "subseteq"), ("supe", "supseteq"),
    ("lnot", "neg"), ("land", "wedge"), ("lor", "vee"), ("ne", "neq"), ("le", "leq"), ("ge", "geq"), ("lbrace", "{"),
    ("smallfrown", "frown"), ("smallsmile", "smile"), ("smallint", "int"),
    ("rbrace", "}"), ("Vert", "|"), ("gets", "leftarrow"), (":", ">"), ("to", "rightarrow"),
    ("iff", "Longleftrightarrow"), ("AA", "angstrom"), ("dots", "ldots"), ("dotsc", "ldots"), ("dotso", "ldots"),
    ("dotsb", "cdots"), ("dotsm", "cdots"), ("owns", "ni"), ("impliedby", "Longleftarrow"), ("thicksim", "sim"),
    ("thickapprox", "approx"), ("varpropto", "propto"), ("shortmid", "mid"), ("shortparallel", "parallel"),
    ("Join", "bowtie"), ("dag", "dagger"), ("ddag", "ddagger"), ("smallsetminus", "setminus"),
    ("vartriangleleft", "lhd"), ("vartriangleright", "rhd"), ("trianglelefteq", "unlhd"),
    ("trianglerighteq", "unrhd"), ("vartriangle", "triangle"), ("Diamond", "lozenge"), ("hslash", "hbar"),
    ("restriction", "upharpoonright"), ("Doteq", "doteqdot"), ("leadsto", "rightsquigarrow"), ("hdots", "ldots"),
    ("mathellipsis", "ldots"), ("dotsi", "cdots"), ("adots", "iddots"), ("Colon", "dblcolon"),
    ("gggtr", "ggg"), ("llless", "lll"), ("weierp", "wp"), ("thetasym", "vartheta"), ("sect", "S"),
    ("mathsterling", "pounds"), ("varvdots", "vdots"), ("hearts", "heartsuit"), ("spades", "spadesuit"),
    ("clubs", "clubsuit"), ("diamonds", "diamondsuit"), ("space", " "), ("nobreakspace", " "), ("newline", "\\"),
    ("relax", "nonumber"), ("nobreak", "nonumber"), ("underbar", "underline"),
    ("colonequals", "coloneq"), ("doublecap", "Cap"), ("doublecup", "Cup"), ("intop", "int"), ("bold", "mathbf"), ("pmb", "boldsymbol"), ("Bbb", "mathbb"),
    ("operatornamewithlimits", "operatorname*"),
];

#[rustfmt::skip]
const DELIMITERS: &[(&str, char)] = &[
    ("(", '('), (")", ')'), ("[", '['), ("]", ']'), ("<", '\u{2329}'), (">", '\u{232A}'), ("/", '/'), ("\\", '\\'),
    ("|", '|'), ("lgroup", '\u{27EE}'), ("rgroup", '\u{27EF}'), ("||", '\u{2016}'), ("Vert", '\u{2016}'),
    ("vert", '|'), ("lvert", '|'), ("rvert", '|'), ("lVert", '\u{2016}'), ("rVert", '\u{2016}'),
    ("lang", '\u{2329}'), ("rang", '\u{232A}'),
    ("uarr", '\u{2191}'), ("darr", '\u{2193}'), ("uArr", '\u{21D1}'), ("dArr", '\u{21D3}'),
    ("Uarr", '\u{21D1}'), ("Darr", '\u{21D3}'),
    ("uparrow", '\u{2191}'), ("downarrow", '\u{2193}'), ("updownarrow", '\u{2195}'), ("Uparrow", '\u{21D1}'),
    ("Downarrow", '\u{21D3}'), ("Updownarrow", '\u{21D5}'), ("backslash", '\\'), ("rangle", '\u{232A}'),
    ("langle", '\u{2329}'), ("rbrace", '}'), ("}", '}'), ("{", '{'), ("lbrace", '{'), ("lceil", '\u{2308}'),
    ("rceil", '\u{2309}'), ("lfloor", '\u{230A}'), ("rfloor", '\u{230B}'), ("ulcorner", '\u{231C}'),
    ("urcorner", '\u{231D}'), ("llcorner", '\u{231E}'), ("lrcorner", '\u{231F}'), ("llbracket", '\u{27E6}'),
    ("rrbracket", '\u{27E7}'), ("lbrack", '['), ("rbrack", ']'), ("lparen", '('), ("rparen", ')'),
    ("arrowvert", '|'), ("Arrowvert", '\u{2016}'),
    ("bracevert", '\u{23AA}'), ("lt", '\u{2329}'), ("gt", '\u{232A}'),
];

#[rustfmt::skip]
const FONTS: &[(&str, FontStyle)] = &[
    ("mathnormal", FontStyle::Default), ("mathrm", FontStyle::Roman), ("textrm", FontStyle::Roman),
    ("rm", FontStyle::Roman), ("mathbf", FontStyle::Bold), ("bf", FontStyle::Bold), ("textbf", FontStyle::Bold),
    ("mathcal", FontStyle::Calligraphic), ("cal", FontStyle::Calligraphic), ("mathscr", FontStyle::Calligraphic),
    ("mathtt", FontStyle::Typewriter), ("texttt", FontStyle::Typewriter), ("mathit", FontStyle::Italic), ("textit", FontStyle::Italic),
    ("mit", FontStyle::Italic), ("mathsf", FontStyle::SansSerif), ("textsf", FontStyle::SansSerif),
    ("mathbbm", FontStyle::Blackboard), ("mathds", FontStyle::Blackboard), ("mathbbold", FontStyle::Blackboard),
    ("mathfrak", FontStyle::Fraktur), ("frak", FontStyle::Fraktur), ("mathbb", FontStyle::Blackboard),
    ("mathbfit", FontStyle::BoldItalic), ("bm", FontStyle::BoldItalic), ("boldsymbol", FontStyle::BoldItalic),
    ("text", FontStyle::Roman),
    ("textnormal", FontStyle::Roman), ("textmd", FontStyle::Roman), ("textup", FontStyle::Roman),
];

#[rustfmt::skip]
const TEXT_SIGNS: &[(&str, char)] = &[
    ("textdollar", '$'), ("textsterling", '\u{A3}'), ("textdegree", '\u{B0}'),
    ("textasciitilde", '~'), ("textasciicircum", '^'), ("textbackslash", '\\'),
    ("textbar", '|'), ("textbardbl", '\u{2016}'), ("textbraceleft", '{'), ("textbraceright", '}'),
    ("textdagger", '\u{2020}'), ("textdaggerdbl", '\u{2021}'), ("textellipsis", '\u{2026}'),
    ("textemdash", '\u{2014}'), ("textendash", '\u{2013}'), ("textgreater", '>'), ("textless", '<'),
    ("textquotedblleft", '\u{201C}'), ("textquotedblright", '\u{201D}'),
    ("textquoteleft", '\u{2018}'), ("textquoteright", '\u{2019}'), ("textregistered", '\u{AE}'),
    ("textunderscore", '_'), ("textpercent", '%'), ("textampersand", '&'), ("texttrademark", '\u{2122}'),
    ("textcopyright", '\u{A9}'), ("textsection", '\u{A7}'), ("textparagraph", '\u{B6}'), ("textbullet", '\u{2022}'),
    ("textexclamdown", '\u{A1}'), ("textquestiondown", '\u{BF}'), ("textyen", '\u{A5}'), ("texteuro", '\u{20AC}'),
    ("textcent", '\u{A2}'), ("textpm", '\u{B1}'), ("texttimes", '\u{D7}'), ("textdiv", '\u{F7}'),
    ("textminus", '\u{2212}'), ("textnumero", '\u{2116}'), ("textlangle", '\u{27E8}'), ("textrangle", '\u{27E9}'),
    ("sect", '\u{A7}'), ("i", '\u{131}'), ("j", '\u{237}'),
];

#[rustfmt::skip]
const TEXT_ACCENTS: &[(&str, Mark)] = &[
    ("'", Mark::Acute), ("\x60", Mark::Grave), ("^", Mark::Hat), ("~", Mark::Tilde),
    ("=", Mark::Bar), (".", Mark::Dot), ("\"", Mark::DoubleDot), ("u", Mark::Breve),
    ("v", Mark::Check), ("r", Mark::Ring), ("H", Mark::DoubleAcute),
];

const fn text_command_entries() -> [(&'static str, Command); TEXT_SIGNS.len() + TEXT_ACCENTS.len()] {
    let mut entries = [("", Command::End); TEXT_SIGNS.len() + TEXT_ACCENTS.len()];
    let mut count = 0;
    let mut index = 0;
    while index < TEXT_SIGNS.len() {
        entries[count] = (TEXT_SIGNS[index].0, Command::Sign(Kind::Ordinary, TEXT_SIGNS[index].1));
        count += 1;
        index += 1;
    }
    index = 0;
    while index < TEXT_ACCENTS.len() {
        entries[count] = (TEXT_ACCENTS[index].0, Command::Accent(TEXT_ACCENTS[index].1));
        count += 1;
        index += 1;
    }
    entries
}

static TEXT_COMMANDS: Names<Command, { TEXT_SIGNS.len() + TEXT_ACCENTS.len() }, 128> =
    Names::new(text_command_entries());

pub(crate) fn text_command(name: &str) -> Option<Command> {
    if name == "(" {
        return Some(Command::InlineMath);
    }
    TEXT_COMMANDS.find(name).copied()
}

#[rustfmt::skip]
const OTHERS: &[(&str, Command)] = &[
    ("N", Command::Sign(Kind::Ordinary, '\u{2115}')), ("R", Command::Sign(Kind::Ordinary, '\u{211D}')),
    ("Z", Command::Sign(Kind::Ordinary, '\u{2124}')), ("Complex", Command::Sign(Kind::Ordinary, '\u{2102}')),
    ("tiny", Command::Size(500)), ("sixptsize", Command::Size(600)), ("scriptsize", Command::Size(700)),
    ("footnotesize", Command::Size(800)), ("small", Command::Size(900)), ("normalsize", Command::Size(1000)),
    ("large", Command::Size(1200)), ("Large", Command::Size(1440)), ("LARGE", Command::Size(1728)),
    ("huge", Command::Size(2074)), ("Huge", Command::Size(2488)),
    ("it", Command::FontDeclaration(FontStyle::Italic)), ("sf", Command::FontDeclaration(FontStyle::SansSerif)),
    ("tt", Command::FontDeclaration(FontStyle::Typewriter)),
    ("emph", Command::Emphasis),
    ("fbox", Command::TextBox), ("framebox", Command::TextBox), ("fcolorbox", Command::FramedColor),
    ("lq", Command::Sign(Kind::Ordinary, '\u{2018}')), ("rq", Command::Sign(Kind::Ordinary, '\u{2019}')),
    ("flat", Command::Sign(Kind::Ordinary, '\u{266D}')),
    ("natural", Command::Sign(Kind::Ordinary, '\u{266E}')),
    ("sharp", Command::Sign(Kind::Ordinary, '\u{266F}')),
    ("clubsuit", Command::Sign(Kind::Ordinary, '\u{2663}')),
    ("diamondsuit", Command::Sign(Kind::Ordinary, '\u{2662}')),
    ("heartsuit", Command::Sign(Kind::Ordinary, '\u{2661}')),
    ("spadesuit", Command::Sign(Kind::Ordinary, '\u{2660}')),
    (",", Command::Space(3)), ("thinspace", Command::Space(3)), (">", Command::Space(4)), ("medspace", Command::Space(4)),
    (";", Command::Space(5)), ("\u{37E}", Command::Space(5)), ("thickspace", Command::Space(5)), ("!", Command::Space(-3)),
    ("negthinspace", Command::Space(-3)), ("enspace", Command::Space(9)), ("quad", Command::Space(18)),
    ("qquad", Command::Space(36)),
    ("enskip", Command::Space(9)), ("negmedspace", Command::Space(-4)), ("negthickspace", Command::Space(-5)),
    ("hspace", Command::Length { in_braces: true }), ("mspace", Command::Length { in_braces: true }),
    ("hskip", Command::Length { in_braces: false }), ("kern", Command::Length { in_braces: false }),
    ("mskip", Command::Length { in_braces: false }), ("mkern", Command::Length { in_braces: false }),
    ("rule", Command::Rule),
    ("displaystyle", Command::Style(LineStyle::Display)), ("textstyle", Command::Style(LineStyle::Text)),
    ("scriptstyle", Command::Style(LineStyle::Script)), ("scriptscriptstyle", Command::Style(LineStyle::ScriptOfScript)),
    ("grave", Command::Accent(Mark::Grave)), ("acute", Command::Accent(Mark::Acute)), ("hat", Command::Accent(Mark::Hat)),
    ("tilde", Command::Accent(Mark::Tilde)), ("bar", Command::Accent(Mark::Bar)), ("breve", Command::Accent(Mark::Breve)),
    ("dot", Command::Accent(Mark::Dot)), ("ddot", Command::Accent(Mark::DoubleDot)), ("dddot", Command::Accent(Mark::TripleDot)),
    ("mathring", Command::Accent(Mark::Ring)), ("check", Command::Accent(Mark::Check)), ("vec", Command::Accent(Mark::Vector)),
    ("widehat", Command::Accent(Mark::WideHat)), ("widetilde", Command::Accent(Mark::WideTilde)),
    ("overleftarrow", Command::Accent(Mark::LeftArrow)), ("overrightarrow", Command::Accent(Mark::RightArrow)),
    ("overleftrightarrow", Command::Accent(Mark::BothArrow)),
    ("overparen", Command::Accent(Mark::Arc)), ("wideparen", Command::Accent(Mark::Arc)),
    ("overarc", Command::Accent(Mark::Arc)),
    ("href", Command::Described), ("class", Command::Described), ("cssId", Command::Described),
    ("style", Command::Described), ("htmlClass", Command::Described),
    ("color", Command::Colored), ("textcolor", Command::Colored), ("colorbox", Command::Colored),
    ("frac", Command::Fraction(None)), ("dfrac", Command::Fraction(Some(LineStyle::Display))),
    ("tfrac", Command::Fraction(Some(LineStyle::Text))), ("cfrac", Command::ContinuedFraction),
    ("binom", Command::Binomial), ("dbinom", Command::Binomial), ("tbinom", Command::Binomial),
    ("over", Command::Over { has_rule: true, brackets: Brackets::None }),
    ("atop", Command::Over { has_rule: false, brackets: Brackets::None }),
    ("choose", Command::Over { has_rule: false, brackets: Brackets::Round }),
    ("brack", Command::Over { has_rule: false, brackets: Brackets::Square }),
    ("brace", Command::Over { has_rule: false, brackets: Brackets::Curly }),
    ("bra", Command::Bra), ("ket", Command::Ket), ("braket", Command::BraKet),
    ("operatorname", Command::OperatorName { limits: false }), ("operatorname*", Command::OperatorName { limits: true }),
    ("mathord", Command::Class(Kind::Underline)), ("mathbin", Command::Class(Kind::BinaryOperator)),
    ("mathrel", Command::Class(Kind::Relation)), ("mathopen", Command::Class(Kind::Open)),
    ("mathclose", Command::Class(Kind::Close)), ("mathpunct", Command::Class(Kind::Punctuation)),
    ("mathinner", Command::Class(Kind::Inner)), ("mathstrut", Command::Strut),
    ("mbox", Command::Font { style: FontStyle::Roman, keeps_spaces: true }),
    ("hbox", Command::Font { style: FontStyle::Roman, keeps_spaces: true }),
    ("checkmark", Command::Sign(Kind::Ordinary, '\u{2713}')),
    ("backepsilon", Command::Sign(Kind::Relation, '\u{3F6}')), ("bigstar", Command::Sign(Kind::Ordinary, '\u{2605}')),
    ("blacklozenge", Command::Sign(Kind::Ordinary, '\u{29EB}')), ("circledS", Command::Sign(Kind::Ordinary, '\u{24C8}')),
    ("Finv", Command::Sign(Kind::Ordinary, '\u{2132}')), ("Game", Command::Sign(Kind::Ordinary, '\u{2141}')),
    ("maltese", Command::Sign(Kind::Ordinary, '\u{2720}')), ("precapprox", Command::Sign(Kind::Relation, '\u{2AB7}')),
    ("succapprox", Command::Sign(Kind::Relation, '\u{2AB8}')), ("subseteqq", Command::Sign(Kind::Relation, '\u{2AC5}')),
    ("supseteqq", Command::Sign(Kind::Relation, '\u{2AC6}')), ("nsubseteqq", Command::Sign(Kind::Relation, '\u{2288}')),
    ("nsupseteqq", Command::Sign(Kind::Relation, '\u{2289}')), ("pitchfork", Command::Sign(Kind::Relation, '\u{22D4}')),
    ("dashrightarrow", Command::Sign(Kind::Relation, '\u{21E2}')), ("dashleftarrow", Command::Sign(Kind::Relation, '\u{21E0}')),
    ("digamma", Command::Sign(Kind::Variable, '\u{3DD}')),
    ("Alpha", Command::Sign(Kind::Variable, '\u{391}')), ("Beta", Command::Sign(Kind::Variable, '\u{392}')),
    ("Epsilon", Command::Sign(Kind::Variable, '\u{395}')), ("Zeta", Command::Sign(Kind::Variable, '\u{396}')),
    ("Eta", Command::Sign(Kind::Variable, '\u{397}')), ("Iota", Command::Sign(Kind::Variable, '\u{399}')),
    ("Kappa", Command::Sign(Kind::Variable, '\u{39A}')), ("Mu", Command::Sign(Kind::Variable, '\u{39C}')),
    ("Nu", Command::Sign(Kind::Variable, '\u{39D}')), ("Omicron", Command::Sign(Kind::Variable, '\u{39F}')),
    ("Rho", Command::Sign(Kind::Variable, '\u{3A1}')), ("Tau", Command::Sign(Kind::Variable, '\u{3A4}')),
    ("Chi", Command::Sign(Kind::Variable, '\u{3A7}')),
    ("mathop", Command::MathOperator), ("plim", Command::ProbabilityLimit),
    ("varlimsup", Command::LimitWithLine { above: true }), ("varliminf", Command::LimitWithLine { above: false }),
    ("sqrt", Command::Root), ("left", Command::Left), ("right", Command::Right),
    ("big", Command::Sized { size: DelimiterSize::Big, closes: false }),
    ("Big", Command::Sized { size: DelimiterSize::Bigger, closes: false }),
    ("bigg", Command::Sized { size: DelimiterSize::Huge, closes: false }),
    ("Bigg", Command::Sized { size: DelimiterSize::Hugest, closes: false }),
    ("bigl", Command::Sized { size: DelimiterSize::Big, closes: false }),
    ("Bigl", Command::Sized { size: DelimiterSize::Bigger, closes: false }),
    ("biggl", Command::Sized { size: DelimiterSize::Huge, closes: false }),
    ("Biggl", Command::Sized { size: DelimiterSize::Hugest, closes: false }),
    ("bigm", Command::Sized { size: DelimiterSize::Big, closes: false }),
    ("Bigm", Command::Sized { size: DelimiterSize::Bigger, closes: false }),
    ("biggm", Command::Sized { size: DelimiterSize::Huge, closes: false }),
    ("Biggm", Command::Sized { size: DelimiterSize::Hugest, closes: false }),
    ("bigr", Command::Sized { size: DelimiterSize::Big, closes: true }),
    ("Bigr", Command::Sized { size: DelimiterSize::Bigger, closes: true }),
    ("biggr", Command::Sized { size: DelimiterSize::Huge, closes: true }),
    ("Biggr", Command::Sized { size: DelimiterSize::Hugest, closes: true }),
    ("overline", Command::Overline), ("underline", Command::Underline), ("boxed", Command::Boxed),
    ("overbrace", Command::Brace { is_above: true }), ("underbrace", Command::Brace { is_above: false }),
    ("phantom", Command::Phantom { has_width: true, has_height: true }),
    ("hphantom", Command::Phantom { has_width: true, has_height: false }),
    ("vphantom", Command::Phantom { has_width: false, has_height: true }),
    ("mathrlap", Command::Lap { left_halves: 0, is_text: false }),
    ("mathclap", Command::Lap { left_halves: 1, is_text: false }),
    ("mathllap", Command::Lap { left_halves: 2, is_text: false }),
    ("rlap", Command::Lap { left_halves: 0, is_text: true }), ("clap", Command::Lap { left_halves: 1, is_text: true }),
    ("llap", Command::Lap { left_halves: 2, is_text: true }), ("smash", Command::Smash),
    ("cancel", Command::Cross { rises: true, falls: false }), ("bcancel", Command::Cross { rises: false, falls: true }),
    ("xcancel", Command::Cross { rises: true, falls: true }), ("middle", Command::Middle),
    ("tag", Command::Tag), ("label", Command::Label), ("nonumber", Command::NoNumber), ("notag", Command::NoNumber),
    ("substack", Command::SubStack),
    ("matrix", Command::PlainMatrix { is_parenthesized: false }),
    ("pmatrix", Command::PlainMatrix { is_parenthesized: true }), ("begin", Command::Begin), ("end", Command::End),
    ("overset", Command::OverSet), ("stackrel", Command::OverSet), ("underset", Command::UnderSet),
    ("xrightarrow", Command::Arrow { character: '\u{2192}', minimum: 1469 }),
    ("xleftarrow", Command::Arrow { character: '\u{2190}', minimum: 1469 }),
    ("xRightarrow", Command::Arrow { character: '\u{21D2}', minimum: 1526 }),
    ("xLeftarrow", Command::Arrow { character: '\u{21D0}', minimum: 1526 }),
    ("xleftrightarrow", Command::Arrow { character: '\u{2194}', minimum: 1750 }),
    ("xLeftrightarrow", Command::Arrow { character: '\u{21D4}', minimum: 1750 }),
    ("xmapsto", Command::Arrow { character: '\u{21A6}', minimum: 1500 }),
    ("xhookleftarrow", Command::Arrow { character: '\u{21A9}', minimum: 1080 }),
    ("xhookrightarrow", Command::Arrow { character: '\u{21AA}', minimum: 1080 }),
    ("xleftharpoonup", Command::Arrow { character: '\u{21BC}', minimum: 888 }),
    ("xleftharpoondown", Command::Arrow { character: '\u{21BD}', minimum: 888 }),
    ("xrightharpoonup", Command::Arrow { character: '\u{21C0}', minimum: 888 }),
    ("xrightharpoondown", Command::Arrow { character: '\u{21C1}', minimum: 888 }),
    ("xleftrightharpoons", Command::Arrow { character: '\u{21CB}', minimum: 1750 }),
    ("xrightleftharpoons", Command::Arrow { character: '\u{21CC}', minimum: 1750 }),
    ("xtofrom", Command::Arrow { character: '\u{21C4}', minimum: 1750 }),
    ("xlongequal", Command::Arrow { character: '=', minimum: 888 }),
    ("xtwoheadleftarrow", Command::Arrow { character: '\u{219E}', minimum: 888 }),
    ("xtwoheadrightarrow", Command::Arrow { character: '\u{21A0}', minimum: 888 }),
    ("bmod", Command::BinaryMod), ("pmod", Command::ParenthesizedMod), ("pod", Command::Parenthesized), ("not", Command::Not),
    ("limits", Command::Limits(true)), ("nolimits", Command::Limits(false)),
    ("allowbreak", Command::AllowBreak), ("\\", Command::LineBreak), ("cr", Command::CarriageReturn),
];

struct Names<T: Copy + 'static, const COUNT: usize, const SLOTS: usize> {
    entries: [(&'static str, T); COUNT],
    slots: [u16; SLOTS],
}

const fn slot(name: &[u8], slots: usize) -> usize {
    let mut hash = 0x811C_9DC5_u32;
    let mut index = 0;
    while index < name.len() {
        hash = (hash ^ name[index] as u32).wrapping_mul(0x0100_0193);
        index += 1;
    }
    (hash ^ (hash >> 15)) as usize % slots
}

const fn is_same(left: &[u8], right: &[u8]) -> bool {
    if left.len() != right.len() {
        return false;
    }
    let mut index = 0;
    while index < left.len() {
        if left[index] != right[index] {
            return false;
        }
        index += 1;
    }
    true
}

impl<T: Copy, const COUNT: usize, const SLOTS: usize> Names<T, COUNT, SLOTS> {
    const fn new(entries: [(&'static str, T); COUNT]) -> Self {
        let mut slots = [0; SLOTS];
        let mut index = 0;
        while index < COUNT {
            let name = entries[index].0.as_bytes();
            let mut at = slot(name, SLOTS);
            while slots[at] != 0 {
                assert!(!is_same(entries[slots[at] as usize - 1].0.as_bytes(), name));
                at = (at + 1) % SLOTS;
            }
            index += 1;
            slots[at] = index as u16;
        }
        Self { entries, slots }
    }

    fn find(&self, name: &str) -> Option<&T> {
        let mut at = slot(name.as_bytes(), SLOTS);
        loop {
            let (known, value) = &self.entries[usize::from(self.slots[at].checked_sub(1)?)];
            if *known == name {
                return Some(value);
            }
            at = (at + 1) % SLOTS;
        }
    }
}

const fn command_count() -> usize {
    let mut count = ALIASES.len() + FONTS.len() + OTHERS.len();
    let mut group = 0;
    while group < SIGNS.len() {
        count += SIGNS[group].1.len();
        group += 1;
    }
    group = 0;
    while group < OPERATORS.len() {
        count += OPERATORS[group].1.len();
        group += 1;
    }
    count
}

const fn command_entries() -> [(&'static str, Command); command_count()] {
    let mut entries = [("", Command::End); command_count()];
    let mut count = 0;
    let mut group = 0;
    while group < SIGNS.len() {
        let (kind, signs) = SIGNS[group];
        let mut index = 0;
        while index < signs.len() {
            entries[count] = (signs[index].0, Command::Sign(kind, signs[index].1));
            count += 1;
            index += 1;
        }
        group += 1;
    }
    group = 0;
    while group < OPERATORS.len() {
        let (limits, operators) = OPERATORS[group];
        let mut index = 0;
        while index < operators.len() {
            entries[count] = (operators[index].0, Command::Operator { name: operators[index].1, limits });
            count += 1;
            index += 1;
        }
        group += 1;
    }
    let mut index = 0;
    while index < ALIASES.len() {
        entries[count] = (ALIASES[index].0, Command::Alias(ALIASES[index].1));
        count += 1;
        index += 1;
    }
    index = 0;
    while index < FONTS.len() {
        let (name, style) = FONTS[index];
        let keeps_spaces = name.len() >= 4 && is_same(name.as_bytes().split_at(4).0, b"text");
        entries[count] = (name, Command::Font { style, keeps_spaces });
        count += 1;
        index += 1;
    }
    index = 0;
    while index < OTHERS.len() {
        entries[count] = OTHERS[index];
        count += 1;
        index += 1;
    }
    entries
}

const fn delimiter_entries() -> [(&'static str, Delimiter); DELIMITERS.len() + 1] {
    let mut entries = [(".", Delimiter::INVISIBLE); DELIMITERS.len() + 1];
    let mut index = 0;
    while index < DELIMITERS.len() {
        entries[index] = (DELIMITERS[index].0, Delimiter::new(DELIMITERS[index].1));
        index += 1;
    }
    entries
}

static COMMANDS: Names<Command, { command_count() }, 2048> = Names::new(command_entries());
static BOUNDARIES: Names<Delimiter, { DELIMITERS.len() + 1 }, 256> = Names::new(delimiter_entries());

const fn pasted_max_count() -> usize {
    let mut count = 0;
    let mut group = 0;
    while group < SIGNS.len() {
        count += SIGNS[group].1.len();
        group += 1;
    }
    group = 0;
    while group < OPERATORS.len() {
        count += OPERATORS[group].1.len();
        group += 1;
    }
    count
}

const fn single_codepoint(text: &str) -> Option<u32> {
    let bytes = text.as_bytes();
    match bytes.len() {
        1 if bytes[0] < 0x80 => Some(bytes[0] as u32),
        2 if bytes[0] & 0xE0 == 0xC0 => Some(((bytes[0] as u32 & 0x1F) << 6) | (bytes[1] as u32 & 0x3F)),
        3 if bytes[0] & 0xF0 == 0xE0 => {
            Some(((bytes[0] as u32 & 0x0F) << 12) | ((bytes[1] as u32 & 0x3F) << 6) | (bytes[2] as u32 & 0x3F))
        }
        4 if bytes[0] & 0xF8 == 0xF0 => Some(
            ((bytes[0] as u32 & 0x07) << 18)
                | ((bytes[1] as u32 & 0x3F) << 12)
                | ((bytes[2] as u32 & 0x3F) << 6)
                | (bytes[3] as u32 & 0x3F),
        ),
        _ => None,
    }
}

const fn pasted_slot(code: u32, slots: usize) -> usize {
    let hash = code.wrapping_mul(0x9E37_79B9);
    (hash ^ (hash >> 16)) as usize % slots
}

struct Pasted<const COUNT: usize, const SLOTS: usize> {
    entries: [(u32, Command); COUNT],
    slots: [u16; SLOTS],
}

impl<const COUNT: usize, const SLOTS: usize> Pasted<COUNT, SLOTS> {
    const fn new() -> Self {
        let mut entries = [(0, Command::End); COUNT];
        let mut slots = [0u16; SLOTS];
        let mut count = 0;
        let mut group = 0;
        while group < SIGNS.len() {
            let (kind, signs) = SIGNS[group];
            let mut index = 0;
            while index < signs.len() {
                let character = signs[index].1;
                let code = character as u32;
                let mut at = pasted_slot(code, SLOTS);
                let mut seen = false;
                while slots[at] != 0 {
                    if entries[slots[at] as usize - 1].0 == code {
                        seen = true;
                        break;
                    }
                    at = (at + 1) % SLOTS;
                }
                if !seen {
                    entries[count] = (code, Command::Sign(kind, character));
                    count += 1;
                    slots[at] = count as u16;
                }
                index += 1;
            }
            group += 1;
        }
        group = 0;
        while group < OPERATORS.len() {
            let (limits, operators) = OPERATORS[group];
            let mut index = 0;
            while index < operators.len() {
                let name = operators[index].1;
                if let Some(code) = single_codepoint(name) {
                    let mut at = pasted_slot(code, SLOTS);
                    let mut seen = false;
                    while slots[at] != 0 {
                        if entries[slots[at] as usize - 1].0 == code {
                            seen = true;
                            break;
                        }
                        at = (at + 1) % SLOTS;
                    }
                    if !seen {
                        entries[count] = (code, Command::Operator { name, limits });
                        count += 1;
                        slots[at] = count as u16;
                    }
                }
                index += 1;
            }
            group += 1;
        }
        Self { entries, slots }
    }

    fn find(&self, character: char) -> Option<Command> {
        let code = character as u32;
        let mut at = pasted_slot(code, SLOTS);
        loop {
            let (known, value) = self.entries[usize::from(self.slots[at].checked_sub(1)?)];
            if known == code {
                return Some(value);
            }
            at = (at + 1) % SLOTS;
        }
    }
}

static PASTED: Pasted<{ pasted_max_count() }, 1024> = Pasted::new();

pub(crate) fn math_text_sign(name: &str) -> Option<Command> {
    if !name.starts_with("text") {
        return None;
    }
    match TEXT_COMMANDS.find(name).copied() {
        found @ Some(Command::Sign(..)) => found,
        _ => None,
    }
}

pub(crate) fn command(name: &str) -> Option<&'static Command> {
    match COMMANDS.find(name) {
        Some(Command::Alias(name)) => COMMANDS.find(name),
        found => found,
    }
}

pub(crate) fn pasted(character: char) -> Option<Command> {
    match character {
        '\u{2212}' => return Some(Command::Sign(Kind::BinaryOperator, character)),
        '·' => return Some(Command::Sign(Kind::BinaryOperator, '\u{22C5}')),
        '∂' => return Some(Command::Sign(Kind::Ordinary, '\u{1D715}')),
        '²' | '³' | '¹' | '⁰' | '⁴'..='⁹' | '₀'..='₉' | '¼'..='¾' => {
            return Some(Command::Sign(Kind::Ordinary, character));
        }
        _ => {}
    }
    PASTED.find(character)
}

pub(crate) fn delimiter(name: &str) -> Option<Delimiter> {
    BOUNDARIES.find(name).copied()
}

pub(crate) fn negation(name: &str) -> Option<Command> {
    let direct = match name {
        "equiv" => Some('\u{2262}'),
        "subset" | "sub" => Some('\u{2284}'),
        "in" | "isin" => Some('\u{2209}'),
        "approx" => Some('\u{2249}'),
        "supset" => Some('\u{2285}'),
        "=" => Some('\u{2260}'),
        "<" => Some('\u{226E}'),
        ">" => Some('\u{226F}'),
        _ => None,
    };
    if let Some(sign) = direct {
        return Some(Command::Sign(Kind::Relation, sign));
    }
    let name = match COMMANDS.find(name)? {
        Command::Alias(name) => *name,
        Command::Sign(..) | Command::Operator { .. } | Command::Space(_) | Command::Style(_) => name,
        _ => return None,
    };
    let mut buffer = [0u8; 64];
    let length = 1 + name.len();
    if length > buffer.len() {
        return None;
    }
    buffer[0] = b'n';
    buffer[1..length].copy_from_slice(name.as_bytes());
    let Ok(negated) = std::str::from_utf8(&buffer[..length]) else {
        return None;
    };
    match command(negated).copied() {
        found @ Some(Command::Sign(..) | Command::Operator { .. } | Command::Space(_) | Command::Style(_)) => found,
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_name_is_found() {
        for (name, command) in COMMANDS.entries {
            assert!(name.len() < 64, "{name}");
            assert_eq!(COMMANDS.find(name), Some(&command), "{name}");
        }
        for (name, target) in ALIASES {
            assert!(command(name).is_some_and(|command| !matches!(command, Command::Alias(_))), "{name} {target}");
        }
        for (name, delimiter) in BOUNDARIES.entries {
            assert_eq!(BOUNDARIES.find(name), Some(&delimiter), "{name}");
        }
        for name in ["", "alph", "alphaa", "ALPHA", "*", "leftrightarrowleftrightarrow"] {
            assert_eq!(COMMANDS.find(name), None, "{name}");
        }
        for (name, character) in TEXT_SIGNS {
            assert_eq!(text_command(name), Some(Command::Sign(Kind::Ordinary, *character)), "{name}");
            let expected = name.starts_with("text").then_some(Command::Sign(Kind::Ordinary, *character));
            assert_eq!(math_text_sign(name), expected, "{name}");
        }
        for (name, mark) in TEXT_ACCENTS {
            assert_eq!(text_command(name), Some(Command::Accent(*mark)), "{name}");
            assert_eq!(math_text_sign(name), None, "{name}");
        }
        assert_eq!(text_command("("), Some(Command::InlineMath));
    }
}
