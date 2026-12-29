#![forbid(unsafe_code)]

use telegram_skin_folder::contracts::parse;

const INPUT: &str = r#"{"contracts":{
    "Button":{"name":"ignored","family":"basic","version":1,"summary":"a","parameters":[],"sample":"",
              "component":"Push","variants":["small","large"],"protected":true},
    "Small":{"family":"basic","version":1,"summary":"a","parameters":["w: Double = 1","t=0","noMap"," padded",":empty"],
             "sample":"","base":"Button","variant":"small","content":true,"component":"Mini","map":{"w":"width","t":"text"},
             "allowedValues":{"t":["A","B"]},"events":{"z":[-2,0,2],"a":[]},"ids":["a","b"],"roles":["link","menu"],
             "sizes":{"w":{"max":"42"}}}
}}"#;

#[test]
fn swift_contracts_and_links() {
    let catalog = parse(INPUT).unwrap();
    let button = &catalog.all["Button"];
    assert_eq!(button.name, "Button");
    assert!(button.protected);
    assert_eq!(button.variants, ["small", "large"]);
    assert!(button.events.is_empty());
    let small = &catalog.all["Small"];
    assert_eq!(small.events["z"], [-2, 0, 2]);
    assert_eq!(small.sizes["w"]["max"], "42");
    assert!(!small.protected);
    assert_eq!(catalog.links["Small"].allowed_values.as_ref().unwrap()["t"], ["A", "B"]);
    assert_eq!(catalog.component("Small"), "Mini");
    assert_eq!(catalog.derived(), ["Small"]);
    let (forwarding, markdown) = include_str!("contracts.txt").split_once("\n\n").unwrap();
    assert_eq!(catalog.forwarding(), format!("{forwarding}\n"));
    assert_eq!(catalog.markdown(), markdown.strip_suffix('\n').unwrap());
}

#[test]
fn swift_decodes_each_table_independently() {
    let expected = parse(INPUT).unwrap();
    let bad_link = INPUT.replace(r#""content":true"#, r#""content":1"#);
    let catalog = parse(&bad_link).unwrap();
    assert!(catalog.links.is_empty());
    assert_eq!(catalog.all, expected.all);
    assert_eq!(catalog.component("Small"), "Small");
    for value in ["false", "null", "9223372036854775808"] {
        let bad_contract = INPUT.replacen(r#""version":1"#, &format!(r#""version":{value}"#), 1);
        let catalog = parse(&bad_contract).unwrap();
        assert!(catalog.all.is_empty());
        assert_eq!(catalog.links, expected.links);
        assert_eq!(catalog.forwarding(), "");
    }
}

#[test]
fn never_round_a_contract_number() {
    for token in ["9007199254740993e0", "1e17", "1.5"] {
        assert!(parse(&INPUT.replace("[-2,0,2]", &format!("[{token}]"))).is_none());
        assert!(parse(&INPUT.replace(r#""version":1"#, &format!(r#""version":{token}"#))).is_none());
    }
    let input = INPUT.replace("[-2,0,2]", "[9007199254740993]");
    assert_eq!(parse(&input).unwrap().all["Small"].events["z"], [9007199254740993]);
}

#[test]
fn paths_keep_missing_parents_and_stop_before_a_repeat() {
    let catalog = parse(r#"{"contracts":{"A":{"base":"B"},"B":{"base":"A"},"C":{"base":"Missing"}}}"#).unwrap();
    assert_eq!(catalog.derived(), ["A", "B", "C"]);
    assert_eq!(catalog.path("A"), ["A", "B"]);
    assert_eq!(catalog.path("C"), ["C", "Missing"]);
    assert_eq!(catalog.path("Missing"), ["Missing"]);
}

#[test]
fn canonically_equivalent_base_and_parameter_names() {
    let input = r#"{"contracts":{
        "é":{"component":"baseAlias","family":"basic","version":1,"summary":"","parameters":[],"sample":""},
        "A":{"base":"e\u0301","family":"basic","version":1,"summary":"","parameters":["e\u0301: T"],"map":{"é":"text"},"sample":""}
    }}"#;
    let catalog = parse(input).unwrap();
    assert_eq!(catalog.forwarding(), "component A(e\u{301}: T) { baseAlias(text: e\u{301}) }\n");
    assert!(parse(r#"{"contracts":{"e\u0301":{}}}"#).is_none());
    assert!(parse(r#"{"contracts":{"A":"#).is_none());
}
