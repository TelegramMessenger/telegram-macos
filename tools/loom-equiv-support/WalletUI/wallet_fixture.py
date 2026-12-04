CURRENCY_FILES = [
    "packages/CurrencyFormat/Sources/CurrencyFormat/TonAmountFormat.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/Strings+CurrencyFormat.swift",
]


def currency_source(repo):
    amounts, strings = [(repo / name).read_text() for name in CURRENCY_FILES]
    return amounts.replace("L.tonAmountFormat", "CurrencyStrings.tonAmountFormat") + "\n" + strings.replace("enum L {", "enum CurrencyStrings {")


def section(source, start, end):
    begin = source.index(start)
    return source[begin:source.index(end, begin)]
