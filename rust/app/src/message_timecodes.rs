#![forbid(unsafe_code)]
use std::ops::Range;
use telegram_text_runs::entities::{Punctuation, mentions, timecodes};

fn version(id:u64)->Option<Punctuation> {
    match id {0=>Some(Punctuation::Unicode15),1=>Some(Punctuation::Unicode16),_=>None}
}

fn units(input:&[u8])->Option<Vec<u16>> {
    let (pairs,[])=input.as_chunks::<2>() else {return None};
    Some(pairs.iter().map(|&word|u16::from_ne_bytes(word)).collect())
}

fn output_ranges(output:&mut[u8],ranges:impl ExactSizeIterator<Item=Range<usize>>)->bool {
    let Some(needed)=ranges.len().checked_mul(8).and_then(|n|n.checked_add(4)) else{return false};
    if output.len()<needed || ranges.len()>u32::MAX as usize{return false}
    output[..4].copy_from_slice(&(ranges.len() as u32).to_ne_bytes());
    for (r,record) in ranges.zip(output[4..needed].chunks_exact_mut(8)) {
        let (Ok(lo),Ok(hi))=(u32::try_from(r.start),u32::try_from(r.end)) else{return false};
        record[..4].copy_from_slice(&lo.to_ne_bytes());record[4..].copy_from_slice(&hi.to_ne_bytes());
    }
    true
}

fn scan_mentions(id:u64,input:&[u8],output:&mut[u8])->bool {
    let (Some(punctuation),Some(text))=(version(id),units(input)) else{return false};
    output_ranges(output,mentions(&text,punctuation).into_iter())
}

fn scan_timecodes(id:u64,input:&[u8],output:&mut[u8])->bool {
    let Some(punctuation)=version(id) else{return false};
    let (words,[])=input.as_chunks::<4>() else{return false};
    let Some(([lo,hi,count],rest))=words.split_at_checked(3) else{return false};
    let duration=f64::from_bits(u64::from(u32::from_ne_bytes(*lo))|(u64::from(u32::from_ne_bytes(*hi))<<32));
    let Some((ranges,text))=(u32::from_ne_bytes(*count) as usize).checked_mul(2).and_then(|n|rest.split_at_checked(n)) else{return false};
    let (ranges,[])=ranges.as_chunks::<2>() else{return false};
    let existing=ranges.iter().map(|&[a,b]|u32::from_ne_bytes(a) as usize..u32::from_ne_bytes(b) as usize).collect::<Vec<_>>();
    let Some(text)=text.iter().map(|&word|u16::try_from(u32::from_ne_bytes(word)).ok()).collect::<Option<Vec<_>>>() else{return false};
    output_ranges(output,timecodes(&text,&existing,duration,punctuation).into_iter().map(|v|v.range))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn words(s:&str)->Vec<u32>{s.split_whitespace().map(|n|n.parse().unwrap()).collect()}
    fn bytes(w:&[u32])->Vec<u8>{w.iter().flat_map(|x|x.to_ne_bytes()).collect()}
    #[test]
    fn wire_replays_original_swift_entity_fixture() {
        for line in include_str!("../../text-runs/tests/entities.txt").lines() {
            let f:Vec<_>=line.split(';').collect();
            let id=if f[6]=="16"{1}else{0};
            let text=words(f[0]);let ranges=words(f[2]);let duration=f[1].parse::<f64>().unwrap().to_bits();
            let mut input=vec![duration as u32,(duration>>32) as u32,(ranges.len()/2) as u32];
            input.extend(&ranges);input.extend(&text);
            let mut out=vec![0;4+8*text.len()];
            let to_words=|buf:&[u8]|buf.chunks_exact(4).map(|w|u32::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
            assert!(scan_timecodes(id,&bytes(&input),&mut out),"{line}");
            let actual=to_words(&out);let expected=words(f[3]).chunks_exact(3).flat_map(|r|[r[0],r[1]]).collect::<Vec<_>>();
            assert_eq!(actual[1..1+actual[0] as usize*2],expected,"{line}");
            let input=text.iter().flat_map(|&x|(x as u16).to_ne_bytes()).collect::<Vec<_>>();
            assert!(scan_mentions(id,&input,&mut out),"{line}");
            let actual=to_words(&out);assert_eq!(actual[1..1+actual[0] as usize*2],words(f[4]),"{line}");
        }
    }

    #[test]
    fn invalid_wire_is_refused() {
        let mut out=[0;32];
        assert!(!scan_mentions(2,&[64,0],&mut out));
        assert!(!scan_mentions(0,&[64],&mut out));
        assert!(!scan_timecodes(0,&bytes(&[0,0,1]),&mut out));
    }
}
loom_bridge::border! {fill telegram_message_mentions = scan_mentions;fill telegram_message_timecodes = scan_timecodes;}
