#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum TokenKind {
    Comment = 1,
    BlockComment,
    Prolog,
    Doctype,
    Cdata,
    Punctuation,
    Property,
    Tag,
    Boolean,
    Number,
    Constant,
    Symbol,
    Deleted,
    Selector,
    AttributeName,
    String,
    Char,
    Builtin,
    Inserted,
    Operator,
    Entity,
    Url,
    Atrule,
    AttributeValue,
    Keyword,
    FunctionDefinition,
    ClassName,
    Function,
    Regex,
    Important,
    Variable,
}

const KINDS: [(TokenKind, &str); 31] = [
    (TokenKind::Comment, "comment"),
    (TokenKind::BlockComment, "block-comment"),
    (TokenKind::Prolog, "prolog"),
    (TokenKind::Doctype, "doctype"),
    (TokenKind::Cdata, "cdata"),
    (TokenKind::Punctuation, "punctuation"),
    (TokenKind::Property, "property"),
    (TokenKind::Tag, "tag"),
    (TokenKind::Boolean, "boolean"),
    (TokenKind::Number, "number"),
    (TokenKind::Constant, "constant"),
    (TokenKind::Symbol, "symbol"),
    (TokenKind::Deleted, "deleted"),
    (TokenKind::Selector, "selector"),
    (TokenKind::AttributeName, "attr-name"),
    (TokenKind::String, "string"),
    (TokenKind::Char, "char"),
    (TokenKind::Builtin, "builtin"),
    (TokenKind::Inserted, "inserted"),
    (TokenKind::Operator, "operator"),
    (TokenKind::Entity, "entity"),
    (TokenKind::Url, "url"),
    (TokenKind::Atrule, "atrule"),
    (TokenKind::AttributeValue, "attr-value"),
    (TokenKind::Keyword, "keyword"),
    (TokenKind::FunctionDefinition, "function-definition"),
    (TokenKind::ClassName, "class-name"),
    (TokenKind::Function, "function"),
    (TokenKind::Regex, "regex"),
    (TokenKind::Important, "important"),
    (TokenKind::Variable, "variable"),
];

impl TokenKind {
    pub fn all() -> impl Iterator<Item = Self> {
        KINDS.iter().map(|&(kind, _)| kind)
    }

    pub fn from_raw(value: u32) -> Option<Self> {
        KINDS.get((value as usize).wrapping_sub(1)).map(|&(kind, _)| kind)
    }

    pub fn theme_key(self) -> &'static str {
        KINDS[self as usize - 1].1
    }

    pub(crate) fn named(name: &[u8]) -> Option<Self> {
        KINDS.iter().find(|(_, key)| key.as_bytes() == name).map(|&(kind, _)| kind)
    }
}
