#![forbid(unsafe_code)]
use telegram_text_runs::links::{Kind, overlay};

fn map(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(length) = i32::try_from(length) else { return false; };
    let (words, []) = input.as_chunks::<4>() else { return false; };
    let Some(([r, l], records)) = words.split_at_checked(2) else { return false; };
    let (Ok(r), Ok(l)) = (usize::try_from(i32::from_ne_bytes(*r)), usize::try_from(i32::from_ne_bytes(*l))) else { return false; };
    let Some((runs, ranges)) = r.checked_mul(3).and_then(|n| records.split_at_checked(n)) else { return false; };
    let Some((links, detected)) = l.checked_mul(2).and_then(|n| ranges.split_at_checked(n)) else { return false; };
    let (runs, []) = runs.as_chunks::<3>() else { return false; };
    let (links, []) = links.as_chunks::<2>() else { return false; };
    let (detected, []) = detected.as_chunks::<2>() else { return false; };
    let Some(runs) = runs.iter().map(|&[a,b,k]| {
        Some((i32::from_ne_bytes(a)..i32::from_ne_bytes(b), match i32::from_ne_bytes(k) {
            0 => Kind::Plain, 1 => Kind::Styled, 2 => Kind::Emoji, _ => return None,
        }))
    }).collect::<Option<Vec<_>>>() else { return false; };
    let ranges = |pairs: &[[[u8;4];2]]| pairs.iter().map(|&[a,b]| i32::from_ne_bytes(a)..i32::from_ne_bytes(b)).collect::<Vec<_>>();
    let Some(plan) = overlay(length, &runs, &ranges(links), &ranges(detected)) else { return false; };
    let Some(needed) = plan.runs.len().checked_mul(4).and_then(|n| n.checked_add(3))
        .and_then(|n| n.checked_add(plan.links.len().checked_mul(3)?)) else { return false; };
    let Ok(needed_i32) = i32::try_from(needed) else { return false; };
    let Some(prefix) = output.get_mut(..4) else { return false; };
    prefix.copy_from_slice(&needed_i32.to_ne_bytes());
    if output.len()/4 < needed { return false; }
    let mut words = output[4..needed*4].chunks_exact_mut(4);
    let mut write = |v:i32| words.next().unwrap().copy_from_slice(&v.to_ne_bytes());
    write(plan.runs.len() as i32);write(plan.links.len() as i32);
    for run in plan.runs {
        write(run.range.start);write(run.range.end);write(run.source.map_or(-1,|i|i as i32));write(i32::from(run.recolor));
    }
    for link in plan.links {write(link.range.start);write(link.range.end);write(link.source as i32);}
    true
}
#[cfg(test)]
mod tests {
    use super::*;
    fn words(s: &str) -> Vec<i32> { s.split_whitespace().map(|n| n.parse().unwrap()).collect() }
    fn bytes(w: &[i32]) -> Vec<u8> { w.iter().flat_map(|x| x.to_ne_bytes()).collect() }
    #[test]
    fn wire_replays_original_swift_overlay_fixture() {
        for line in include_str!("../../text-runs/tests/links.txt").lines() {
            let f: Vec<_> = line.split('|').collect();
            let runs=words(f[1]);let links=words(f[2]);let detected=words(f[3]);
            let mut input=vec![(runs.len()/3) as i32,(links.len()/2) as i32];
            input.extend(runs);input.extend(links);input.extend(detected);
            let input=bytes(&input);let length=f[0].parse().unwrap();
            let mut out=[0;4];assert!(!map(length,&input,&mut out));
            let needed=i32::from_ne_bytes(out);
            if f.len()!=6 {assert_eq!(needed,0,"{line}");continue;}
            let mut out=vec![0;needed as usize*4];assert!(map(length,&input,&mut out),"{line}");
            let words:Vec<_>=out.chunks_exact(4).map(|w|i32::from_ne_bytes(w.try_into().unwrap())).collect();
            let boundary=3+words[1] as usize*4;
            assert_eq!(words[3..boundary],self::words(f[4]),"{line}");
            assert_eq!(words[boundary..],self::words(f[5]),"{line}");
        }
    }

    #[test]
    fn rejects_invalid_kind_and_short_input() {
        let mut out=[0;32];
        assert!(!map(2,&bytes(&[1,0,0,1,7,0,1]),&mut out));
        assert!(!map(2,&bytes(&[1,0,0]),&mut out));
        assert!(!map(u64::MAX,&bytes(&[0,0]),&mut out));
    }
}
loom_bridge::border! {fill telegram_link_overlay = map;}
