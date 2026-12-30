use telegram_caption_offsets::{Item, Plan, offsets};
fn old(length: i64, items: &[Item]) -> Vec<Plan> {
    let mut accepted = Vec::<Item>::new();
    let mut selected = vec![false; items.len()];
    for (i, item) in items.iter().enumerate().rev() {
        if item.emoji && item.start >= accepted.last().map_or(0, |x| x.end)
            && item.end <= length && item.start < item.end {
            accepted.push(*item);
            selected[i] = true;
        }
    }
    let mapped = |offset: i64| {
        let mut result = offset.clamp(0, length);
        for r in accepted.iter().filter(|r| r.start < offset) {
            result += if offset < r.end { r.start - offset } else { 2 - (r.end - r.start) };
        }
        result
    };
    items.iter().zip(selected).map(|(i, selected)| Plan { start:mapped(i.start), end:mapped(i.end),
        selected, replacement:i.emoji && accepted.iter().any(|r| r.start==i.start && r.end==i.end) }).collect()
}
#[test]
fn duplicates_and_clipping() {
    let i = [Item{ start:22,end:30,emoji:false },Item{ start:4,end:10,emoji:true },Item{ start:4,end:8,emoji:true },
        Item{start:4,end:8,emoji:true},Item{start:3,end:6,emoji:false},Item{start:-5,end:1,emoji:true}];
    assert_eq!(offsets(20,&i).unwrap(), old(20,&i));
    assert_eq!(offsets(-1,&i),None);
    assert_eq!(offsets(20,&[i[5],i[0]]),None);
    assert_eq!(offsets(20,&[Item{start:2,end:1,emoji:false}]),None);
}
#[test]
fn randomized_reference() {
    let mut s=76u64;
    let mut rnd=|n:u64| {s=s.wrapping_mul(6364136223846793005).wrapping_add(1);(s>>32)%n};
    for _ in 0..10_000 {
        let len=rnd(300) as i64;
        let mut items=(0..rnd(130)).map(|_| {
            let start=rnd(400) as i64-50;
            Item{start,end:start+rnd(50) as i64,emoji:rnd(4)==0}
        }).collect::<Vec<_>>();
        items.sort_by_key(|i| std::cmp::Reverse(i.start));
        assert_eq!(offsets(len,&items).unwrap(),old(len,&items));
    }
}

#[test]
fn descending_starts_with_arbitrary_ends() {
    let len = 42;
    let items = [
        Item { start: 45, end: i64::MAX, emoji: true },
        Item { start: 39, end: 42, emoji: true },
        Item { start: 39, end: 42, emoji: true },
        Item { start: 36, end: 40, emoji: false },
        Item { start: 20, end: 40, emoji: false },
        Item { start: 20, end: 23, emoji: true },
        Item { start: 18, end: 21, emoji: false },
        Item { start: 15, end: 19, emoji: true },
        Item { start: 7, end: 39, emoji: false },
        Item { start: 7, end: 15, emoji: true },
        Item { start: 0, end: 7, emoji: true },
        Item { start: i64::MIN, end: i64::MAX, emoji: false },
    ];
    assert_eq!(offsets(len, &items).unwrap(), old(len, &items));
    let no_replacements: Vec<_> = items.iter().map(|item| Item { emoji: false, ..*item }).collect();
    assert_eq!(offsets(len, &no_replacements).unwrap(), old(len, &no_replacements));
}
