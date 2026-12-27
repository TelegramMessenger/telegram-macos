#![forbid(unsafe_code)]

#[path = "src/index.rs"]
mod index;

use std::collections::HashSet;
use std::env;
use std::fmt::Write;
use std::fs;
use std::path::Path;
use telegram_characters::{canonical, composed};

const SOURCE: &str = "words.txt";
const SINGLE_LANGUAGES: [&str; 21] = [
    "am", "bn", "bo", "chr", "el", "gu", "he", "hy", "ka", "km", "kn", "ko", "lo", "ml", "my",
    "or", "pa", "si", "ta", "te", "th",
];
const EXTRA_LANGUAGES: [&str; 3] = ["ja", "zh-Hans", "zh-Hant"];
const SIMPLIFIED_HAN: &str = "们这个来为说会时没对吗过还后开见让给样话问间点两现发动头长经进学气觉听谢请电车门东边钱爱欢国实应该难岁亲儿买卖认识谁业书写帮习从当机关变号报设备务员网络线图语译输错误选择联户录传张妈爷师飞鸡鱼马鸟龙风云阳阴热凉红绿蓝银铁钟脑脸脚体医药疗伤紧轻简单复杂验证码标题颜处连断续继结组织级纪约统编辑订购账费价质资产总类数据库读词诉讨论许访评诚谈调课谓贵赛赶赢跃转较辆达迁运远违迟适释针钥链销锁镇队阶际陆陈险随隐页项顺须顾预领频额饭饮馆驾骑黄齐龄乐礼节圣庆贺场万与专严丽举义乌乡争亚仅优伟侧俩债偿兰兴养军农决况净减击则刚创剧办劝励劳势华协卫却厂厅历压厌厨县参双叶叹吓启园围圆坏坚块墙声够夹夺奋奖妇娱孙宁宝审宫宽宾寻导寿将尔尝尽层属岛币帅带广庄庙废异弃弹强归彻态怀恋恶恼惊惯惨愿懒戏战执扩扫扬扰抢护担拟拥拦挂挤挥损换摄摆摇敌旧显晒晓暂术杀权条杨极构枪柜树桥梦检楼欧残毕汇汉汤沟泪泽洁浅测济浓润涨渐温湾湿满滚灭灯灵灾炉烂烟烦烧牵犹独狱猎猪猫献环画畅疯盖盘监盐矿础确祸离种积称稳穷竞笔签筑筹粮纯纳练细终绍绝绪维综缓缘缩罗罚职肃肠肤肿胀胁胆胜胶脱腾舰艺苏苹荐荣获营虑虚虽补衬袜装览规视触计训议讯记讲诗详诺负财责败货贩贪贫贴贷赏赖赞踪轨轮软载辞辩递逻遗邮邻郑酱鉴钓钢铃铜铺键镜闪闭闲闷闹闻阅阵雾静韩顶顿饰饱饼饿驱驶驻骂骗鲜鸭麦龟于";
const TRADITIONAL_HAN: &str = "們這個來為說會時沒對嗎過還後開見讓給樣話問間點兩現發動頭長經進學氣覺聽謝請電車門東邊錢愛歡國實應該難歲親兒買賣認識誰業書寫幫習從當機關變號報設備務員網絡線圖語譯輸錯誤選擇聯戶錄傳張媽爺師飛雞魚馬鳥龍風雲陽陰熱涼紅綠藍銀鐵鐘腦臉腳體醫藥療傷緊輕簡單複雜驗證碼標題顏處連斷續繼結組織級紀約統編輯訂購賬費價質資產總類數據庫讀詞訴討論許訪評誠談調課謂貴賽趕贏躍轉較輛達遷運遠違遲適釋針鑰鏈銷鎖鎮隊階際陸陳險隨隱頁項順須顧預領頻額飯飲館駕騎黃齊齡樂禮節聖慶賀場萬與專嚴麗舉義烏鄉爭亞僅優偉側倆債償蘭興養軍農決況淨減擊則剛創劇辦勸勵勞勢華協衛卻廠廳歷壓厭廚縣參雙葉嘆嚇啟園圍圓壞堅塊牆聲夠夾奪奮獎婦娛孫寧寶審宮寬賓尋導壽將爾嘗盡層屬島幣帥帶廣莊廟廢異棄彈強歸徹態懷戀惡惱驚慣慘願懶戲戰執擴掃揚擾搶護擔擬擁攔掛擠揮損換攝擺搖敵舊顯曬曉暫術殺權條楊極構槍櫃樹橋夢檢樓歐殘畢匯漢湯溝淚澤潔淺測濟濃潤漲漸溫灣濕滿滾滅燈靈災爐爛煙煩燒牽猶獨獄獵豬貓獻環畫暢瘋蓋盤監鹽礦礎確禍離種積稱穩窮競筆簽築籌糧純納練細終紹絕緒維綜緩緣縮羅罰職肅腸膚腫脹脅膽勝膠脫騰艦藝蘇蘋薦榮獲營慮虛雖補襯襪裝覽規視觸計訓議訊記講詩詳諾負財責敗貨販貪貧貼貸賞賴贊蹤軌輪軟載辭辯遞邏遺郵鄰鄭醬鑒釣鋼鈴銅鋪鍵鏡閃閉閒悶鬧聞閱陣霧靜韓頂頓飾飽餅餓驅駛駐罵騙鮮鴨麥龜於";
const JAPANESE_HAN: &str = "駅円図売読広変対戻歩気楽検権歳済発県圏焼庁応沢浜桜働込畑峠帰悪戦拡様渋労単厳巻払抜拠捜掲暦枠歯毎浄滝";

fn main() {
    println!("cargo:rerun-if-changed={SOURCE}");
    let source = fs::read_to_string(SOURCE).unwrap();
    let mut output = String::new();
    let mut all_languages = Vec::new();
    for script in ["latin", "cyrillic", "arabic", "devanagari"] {
        let lists: Vec<_> = source
            .lines()
            .filter_map(|line| {
                let mut fields = line.splitn(3, '\t');
                let group = fields.next()?;
                let code = fields.next()?;
                let words = fields.next()?;
                (group == script).then_some((code, words))
            })
            .collect();
        assert!(!lists.is_empty(), "missing language list {script}");
        for &(code, _) in &lists {
            all_languages.push(code);
        }
        write_model(&mut output, &script.to_uppercase(), &lists);
    }
    all_languages.extend_from_slice(&SINGLE_LANGUAGES);
    all_languages.extend_from_slice(&EXTRA_LANGUAGES);
    writeln!(output, "pub const LANGUAGES: [&str; {}] = {all_languages:?};", all_languages.len()).unwrap();
    writeln!(output, "const SINGLE_LANGUAGES: [&str; {}] = {SINGLE_LANGUAGES:?};", SINGLE_LANGUAGES.len()).unwrap();
    write_chars(&mut output, "SIMPLIFIED_HAN", SIMPLIFIED_HAN);
    write_chars(&mut output, "TRADITIONAL_HAN", TRADITIONAL_HAN);
    write_chars(&mut output, "JAPANESE_HAN", JAPANESE_HAN);
    fs::write(Path::new(&env::var_os("OUT_DIR").unwrap()).join("models.rs"), output).unwrap();
}

fn write_chars(output: &mut String, name: &str, text: &str) {
    let mut chars: Vec<char> = text.chars().collect();
    chars.sort_unstable();
    chars.dedup();
    writeln!(output, "static {name}: &[char] = &{chars:?};").unwrap();
}

fn write_model(output: &mut String, name: &str, lists: &[(&str, &str)]) {
    const PAIR_SMOOTHING: usize = 80;
    const LETTER_SMOOTHING: f64 = 0.5;

    let n = lists.len();
    let mut alphabet = vec![' '];
    let mut entries = Vec::new();
    let mut texts = Vec::new();
    for (language, &(_, list)) in lists.iter().enumerate() {
        let words: Vec<_> = list.split_ascii_whitespace().collect();
        let rank = |i: usize| 1.0 / (i as f64 + 6.0);
        let sum: f64 = (0..words.len()).map(rank).sum();
        let originals: HashSet<_> = words.iter().map(|word| composed(word)).collect();
        let mut text = vec![0];
        for (i, word) in words.iter().enumerate() {
            let probability = rank(i) / sum;
            entries.push((composed(word).into_owned(), language, probability));
            let plain: String = word.chars().map(without_accent).collect();
            let key = composed(&plain);
            if !originals.contains(&key) {
                entries.push((key.into_owned(), language, probability));
            }
            for letter in word.chars() {
                let index = alphabet.iter().position(|&c| c == letter).unwrap_or_else(|| {
                    alphabet.push(letter);
                    alphabet.len() - 1
                });
                text.push(index);
            }
            text.push(0);
        }
        texts.push(text);
    }
    entries.sort_by_key(|(word, _, _)| index::bucket(word));
    let offsets: Vec<_> = (0..=index::BUCKETS)
        .map(|bucket| entries.partition_point(|(word, _, _)| index::bucket(word) < bucket))
        .collect();
    let mut keys = String::new();
    let mut listings = Vec::new();
    for (word, language, probability) in entries {
        let start = keys.len();
        keys.push_str(&word);
        listings.push((start, word.len(), language, probability));
    }

    let width = alphabet.len() + 1;
    let mut numbers = vec![width - 1; *alphabet.iter().max().unwrap() as usize + 1];
    for (i, &letter) in alphabet.iter().enumerate() {
        numbers[letter as usize] = i;
    }
    let mut rows = vec![0; width * width];
    let mut pairs = vec![0usize; n];
    let mut openings = vec![PAIR_SMOOTHING; width * n];
    let mut letters = vec![LETTER_SMOOTHING; width * n];
    for (language, text) in texts.iter().enumerate() {
        for pair in text.windows(2) {
            let row = &mut rows[pair[0] * width + pair[1]];
            if *row == 0 {
                *row = pairs.len() / n;
                pairs.resize(pairs.len() + n, 0);
            }
            pairs[*row * n + language] += 1;
            openings[pair[0] * n + language] += 1;
            letters[pair[1] * n + language] += 1.0;
        }
        let total = (text.len() - 1) as f64 + LETTER_SMOOTHING * width as f64;
        for value in letters[language..].iter_mut().step_by(n) {
            *value = *value / total * PAIR_SMOOTHING as f64;
        }
    }
    let languages: Vec<_> = lists.iter().map(|&(code, _)| code).collect();
    writeln!(
        output,
        "pub static {name}: Model = Model {{
        languages: &{languages:?}, keys: {keys:?}, offsets: &{offsets:?}, listings: &{listings:?},
        width: {width}, numbers: &{numbers:?}, rows: &{rows:?}, pairs: &{pairs:?},
        openings: &{openings:?}, letters: &{letters:?}
    }};"
    )
    .unwrap();
}

fn without_accent(letter: char) -> String {
    match letter {
        'ł' => "l".into(),
        'đ' | 'ð' => "d".into(),
        'ı' => "i".into(),
        'ø' => "o".into(),
        'æ' => "ae".into(),
        'ß' => "ss".into(),
        'ё' => "е".into(),
        '\u{c0}'..='\u{2af}' | '\u{1e00}'..='\u{1eff}' => canonical(&letter.to_string()).chars().take(1).collect(),
        _ => letter.to_string(),
    }
}
