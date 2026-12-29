#![forbid(unsafe_code)]
use telegram_text_runs::blocks::{Entity,Kind,separate};

fn map(length:u64,input:&[u8],output:&mut[u8])->bool {
    let Ok(length)=i64::try_from(length) else{return false};
    let (records,[])=input.as_chunks::<24>() else{return false};
    let Some(entities)=records.iter().map(|record|{
        let (words,[])=record.as_chunks::<8>() else{return None};
        let lower=i64::from_ne_bytes(words[0]);let upper=i64::from_ne_bytes(words[1]);
        if lower>upper{return None}
        let kind=match i64::from_ne_bytes(words[2]){0=>Kind::Other,1=>Kind::Quote,2=>Kind::Pre(0),_=>return None};
        Some(Entity{range:lower..upper,kind})
    }).collect::<Option<Vec<_>>>() else{return false};
    let marks=separate(&entities,length);
    let Some(needed)=marks.len().checked_mul(24).and_then(|n|n.checked_add(8)) else{return false};
    if output.len()<needed{return false}
    output[..8].copy_from_slice(&(marks.len() as i64).to_ne_bytes());
    for (record,mark) in output[8..needed].chunks_exact_mut(24).zip(marks){
        record[..8].copy_from_slice(&mark.range.start.to_ne_bytes());
        record[8..16].copy_from_slice(&mark.range.end.to_ne_bytes());
        record[16..].copy_from_slice(&mark.source.map_or(-1,|i|i as i64).to_ne_bytes());
    }
    true
}
#[cfg(test)]
mod tests {
    use super::*;
    fn bytes(w:&[i64])->Vec<u8>{w.iter().flat_map(|x|x.to_ne_bytes()).collect()}
    #[test]
    fn wire_replays_original_swift_without_paragraph_edits() {
        for line in include_str!("../../text-runs/tests/blocks.txt").lines() {
            let f:Vec<Vec<i64>>=line.split('|').map(|s|s.split_whitespace().map(|n|n.parse().unwrap()).collect()).collect();
            if f[0][0]!=0 {continue}
            let text=String::from_utf8(f[1].iter().map(|&b|b as u8).collect()).unwrap();
            let input:Vec<_>=f[2].chunks_exact(3).flat_map(|r|[r[0],r[1],r[2].min(2)]).collect();
            let mut out=vec![0;8+input.len()*16];
            assert!(map(text.encode_utf16().count() as u64,&bytes(&input),&mut out),"{line}");
            let words:Vec<_>=out.chunks_exact(8).map(|w|i64::from_ne_bytes(w.try_into().unwrap())).collect();
            let result:Vec<_>=words[1..1+words[0] as usize*3].chunks_exact(3).flat_map(|r|{
                let kind=if r[2]<0{-1}else{let i=r[2] as usize;match f[2][i*3+2]{0=>100+i as i64,1=>10+i as i64,k=>k}};
                [r[0],r[1],kind]
            }).collect();
            assert_eq!(result,f[5],"{line}");
        }
    }

    #[test]
    fn rejects_bad_wire_and_small_output() {
        let mut out=[0;32];
        assert!(!map(2,&bytes(&[2,1,1]),&mut out));
        assert!(!map(2,&bytes(&[0,2,3]),&mut out));
        assert!(!map(2,&bytes(&[0,2,1]),&mut out[..31]));
        assert!(map(2,&bytes(&[0,2,1]),&mut out));
    }
}
loom_bridge::border! {fill telegram_separate_block_entities = map;}
