use std::{collections::HashMap, sync::LazyLock};

const OTHERS: &str = "notequal ≠ infinity ∞ lessequal ≤ greaterequal ≥ partialdiff ∂ summation ∑ product ∏ pi π integral ∫ Omega Ω radical √ approxequal ≈ Delta ∆ lozenge ◊ Euro € Gbreve Ğ gbreve ğ Idotaccent İ Scedilla Ş scedilla ş Cacute Ć cacute ć Ccaron Č ccaron č dcroat đ Dcroat Đ Abreve Ă abreve ă Aogonek Ą aogonek ą Dcaron Ď dcaron ď Ecaron Ě ecaron ě Eogonek Ę eogonek ę Lacute Ĺ lacute ĺ Lcaron Ľ lcaron ľ Nacute Ń nacute ń Ncaron Ň ncaron ň Ohungarumlaut Ő ohungarumlaut ő Racute Ŕ racute ŕ Rcaron Ř rcaron ř Sacute Ś sacute ś Tcaron Ť tcaron ť Tcommaaccent Ţ tcommaaccent ţ Uhungarumlaut Ű uhungarumlaut ű Uring Ů uring ů Zacute Ź zacute ź Zdotaccent Ż zdotaccent ż Amacron Ā amacron ā Emacron Ē emacron ē Imacron Ī imacron ī Omacron Ō omacron ō Umacron Ū umacron ū Alpha Α Beta Β Gamma Γ Epsilon Ε Zeta Ζ Eta Η Theta Θ Iota Ι Kappa Κ Lambda Λ Mu Μ Nu Ν Xi Ξ Omicron Ο Pi Π Rho Ρ Sigma Σ Tau Τ Upsilon Υ Phi Φ Chi Χ Psi Ψ alpha α beta β gamma γ delta δ epsilon ε epsilon1 ϵ zeta ζ eta η theta θ theta1 ϑ iota ι kappa κ lambda λ nu ν xi ξ omicron ο rho ρ rho1 ϱ sigma σ sigma1 ς tau τ upsilon υ phi φ phi1 ϕ chi χ psi ψ omega ω omega1 ϖ Upsilon1 ϒ universal ∀ existential ∃ suchthat ∋ asteriskmath ∗ congruent ≅ therefore ∴ perpendicular ⊥ similar ∼ minute ′ second ″ club ♣ diamond ♦ heart ♥ spade ♠ arrowboth ↔ arrowleft ← arrowup ↑ arrowright → arrowdown ↓ proportional ∝ equivalence ≡ aleph ℵ Ifraktur ℑ Rfraktur ℜ weierstrass ℘ circlemultiply ⊗ circleplus ⊕ emptyset ∅ intersection ∩ union ∪ propersuperset ⊃ reflexsuperset ⊇ notsubset ⊄ propersubset ⊂ reflexsubset ⊆ element ∈ notelement ∉ angle ∠ gradient ∇ dotmath ⋅ logicaland ∧ logicalor ∨ arrowdblboth ⇔ arrowdblleft ⇐ arrowdblup ⇑ arrowdblright ⇒ arrowdbldown ⇓ angleleft 〈 angleright 〉 ff ﬀ ffi ﬃ ffl ﬄ nbspace \u{A0} sfthyphen \u{AD} dotlessj ȷ afii61352 № checkmark ✓ filledbox ■ H18533 ■ openbullet ◦ apple \u{F8FF} franc ₣";
const CYRILLIC_AFII: &str = "afii10023 Ё afii10051 Ђ afii10052 Ѓ afii10053 Є afii10054 Ѕ afii10055 І afii10056 Ї afii10057 Ј afii10058 Љ afii10059 Њ afii10060 Ћ afii10061 Ќ afii10062 Ў afii10145 Џ afii10017 А afii10018 Б afii10019 В afii10020 Г afii10021 Д afii10022 Е afii10024 Ж afii10025 З afii10026 И afii10027 Й afii10028 К afii10029 Л afii10030 М afii10031 Н afii10032 О afii10033 П afii10034 Р afii10035 С afii10036 Т afii10037 У afii10038 Ф afii10039 Х afii10040 Ц afii10041 Ч afii10042 Ш afii10043 Щ afii10044 Ъ afii10045 Ы afii10046 Ь afii10047 Э afii10048 Ю afii10049 Я afii10065 а afii10066 б afii10067 в afii10068 г afii10069 д afii10070 е afii10072 ж afii10073 з afii10074 и afii10075 й afii10076 к afii10077 л afii10078 м afii10079 н afii10080 о afii10081 п afii10082 р afii10083 с afii10084 т afii10085 у afii10086 ф afii10087 х afii10088 ц afii10089 ч afii10090 ш afii10091 щ afii10092 ъ afii10093 ы afii10094 ь afii10095 э afii10096 ю afii10097 я afii10071 ё afii10099 ђ afii10100 ѓ afii10101 є afii10102 ѕ afii10103 і afii10104 ї afii10105 ј afii10106 љ afii10107 њ afii10108 ћ afii10109 ќ afii10110 ў afii10193 џ afii10146 Ѣ afii10194 ѣ afii10147 Ѳ afii10195 ѳ afii10148 Ѵ afii10196 ѵ afii10050 Ґ afii10098 ґ afii10846 ә afii10063 \u{F6C4} afii10064 \u{F6C5} afii10192 \u{F6C6} afii10831 \u{F6C7} afii10832 \u{F6C8}";
const HEBREW_AFII: &str = "afii57799 \u{5B0} afii57801 \u{5B1} afii57800 \u{5B2} afii57802 \u{5B3} afii57793 \u{5B4} afii57794 \u{5B5} afii57795 \u{5B6} afii57798 \u{5B7} afii57797 \u{5B8} afii57806 \u{5B9} afii57796 \u{5BB} afii57807 \u{5BC} afii57839 \u{5BD} afii57645 \u{5BE} afii57841 \u{5BF} afii57842 \u{5C0} afii57804 \u{5C1} afii57803 \u{5C2} afii57658 \u{5C3} afii57664 א afii57665 ב afii57666 ג afii57667 ד afii57668 ה afii57669 ו afii57670 ז afii57671 ח afii57672 ט afii57673 י afii57674 ך afii57675 כ afii57676 ל afii57677 ם afii57678 מ afii57679 ן afii57680 נ afii57681 ס afii57682 ע afii57683 ף afii57684 פ afii57685 ץ afii57686 צ afii57687 ק afii57688 ר afii57689 ש afii57690 ת afii57716 װ afii57717 ױ afii57718 ײ afii57705 ײַ afii57694 שׁ afii57695 שׂ afii57723 וּ afii57700 וֹ";
const ARABIC_AFII: &str = "afii57388 \u{60C} afii57403 \u{61B} afii57407 \u{61F} afii57409 ء afii57410 آ afii57411 أ afii57412 ؤ afii57413 إ afii57414 ئ afii57415 ا afii57416 ب afii57417 ة afii57418 ت afii57419 ث afii57420 ج afii57421 ح afii57422 خ afii57423 د afii57424 ذ afii57425 ر afii57426 ز afii57427 س afii57428 ش afii57429 ص afii57430 ض afii57431 ط afii57432 ظ afii57433 ع afii57434 غ afii57440 ـ afii57441 ف afii57442 ق afii57443 ك afii57444 ل afii57445 م afii57446 ن afii57470 ه afii57448 و afii57449 ى afii57450 ي afii57451 \u{64B} afii57452 \u{64C} afii57453 \u{64D} afii57454 \u{64E} afii57455 \u{64F} afii57456 \u{650} afii57457 \u{651} afii57458 \u{652} afii57392 ٠ afii57393 ١ afii57394 ٢ afii57395 ٣ afii57396 ٤ afii57397 ٥ afii57398 ٦ afii57399 ٧ afii57400 ٨ afii57401 ٩ afii57381 \u{66A} afii63167 \u{66D} afii57511 ٹ afii57506 پ afii57507 چ afii57512 ڈ afii57513 ڑ afii57508 ژ afii57505 ڤ afii57509 گ afii57514 ں afii57519 ے afii57534 ە";
const GREEK_AND_LATIN1: &str = "nonbreakingspace \u{A0} softhyphen \u{AD} overscore ¯ mu1 µ middot \u{B7} numeralsigngreek ʹ numeralsignlowergreek ͵ ypogegrammeni ͺ questiongreek \u{37E} tonos ΄ dialytikatonos ΅ dieresistonos ΅ Alphatonos Ά anoteleia \u{387} Epsilontonos Έ Etatonos Ή Iotatonos Ί Omicrontonos Ό Upsilontonos Ύ Omegatonos Ώ iotadieresistonos ΐ Deltagreek Δ Omegagreek Ω Iotadieresis Ϊ Upsilondieresis Ϋ alphatonos ά epsilontonos έ etatonos ή iotatonos ί upsilondieresistonos ΰ mugreek μ sigmafinal ς iotadieresis ϊ upsilondieresis ϋ omicrontonos ό upsilontonos ύ omegatonos ώ betasymbolgreek ϐ thetasymbolgreek ϑ Upsilonhooksymbol ϒ Upsilonacutehooksymbolgreek ϓ Upsilondieresishooksymbolgreek ϔ phisymbolgreek ϕ pisymbolgreek ϖ Stigmagreek Ϛ Digammagreek Ϝ Koppagreek Ϟ Sampigreek Ϡ kappasymbolgreek ϰ rhosymbolgreek ϱ sigmalunatesymbolgreek ϲ yotgreek ϳ";
const LATIN_EXTENDED: &str = "Ccircumflex Ĉ ccircumflex ĉ Cdot Ċ Cdotaccent Ċ cdot ċ cdotaccent ċ Dslash Đ dmacron đ Ebreve Ĕ ebreve ĕ Edot Ė Edotaccent Ė edot ė edotaccent ė Gcircumflex Ĝ gcircumflex ĝ Gdot Ġ Gdotaccent Ġ gdot ġ gdotaccent ġ Gcedilla Ģ Gcommaaccent Ģ gcedilla ģ gcommaaccent ģ Hcircumflex Ĥ hcircumflex ĥ Hbar Ħ hbar ħ Itilde Ĩ itilde ĩ Ibreve Ĭ ibreve ĭ Iogonek Į iogonek į Idot İ IJ Ĳ ij ĳ Jcircumflex Ĵ jcircumflex ĵ Kcedilla Ķ Kcommaaccent Ķ kcedilla ķ kcommaaccent ķ kgreenlandic ĸ Lcedilla Ļ Lcommaaccent Ļ lcedilla ļ lcommaaccent ļ Ldot Ŀ Ldotaccent Ŀ ldot ŀ ldotaccent ŀ Ncedilla Ņ Ncommaaccent Ņ ncedilla ņ ncommaaccent ņ napostrophe ŉ quoterightn ŉ Eng Ŋ eng ŋ Obreve Ŏ obreve ŏ Odblacute Ő odblacute ő Rcedilla Ŗ Rcommaaccent Ŗ rcedilla ŗ rcommaaccent ŗ Scircumflex Ŝ scircumflex ŝ Tcedilla Ţ tcedilla ţ Tbar Ŧ tbar ŧ Utilde Ũ utilde ũ Ubreve Ŭ ubreve ŭ Udblacute Ű udblacute ű Uogonek Ų uogonek ų Wcircumflex Ŵ wcircumflex ŵ Ycircumflex Ŷ ycircumflex ŷ Zdot Ż zdot ż longs ſ slong ſ Acaron Ǎ acaron ǎ Icaron Ǐ icaron ǐ Ocaron Ǒ ocaron ǒ Ucaron Ǔ ucaron ǔ Udieresismacron Ǖ udieresismacron ǖ Udieresisacute Ǘ udieresisacute ǘ Udieresiscaron Ǚ udieresiscaron ǚ Udieresisgrave Ǜ udieresisgrave ǜ Scommaaccent Ș scommaaccent ș";
const VIETNAMESE: &str = "Aringbelow Ḁ aringbelow ḁ Bdotaccent Ḃ bdotaccent ḃ Bdotbelow Ḅ bdotbelow ḅ Blinebelow Ḇ blinebelow ḇ Ccedillaacute Ḉ ccedillaacute ḉ Ddotaccent Ḋ ddotaccent ḋ Ddotbelow Ḍ ddotbelow ḍ Dlinebelow Ḏ dlinebelow ḏ Dcedilla Ḑ dcedilla ḑ Dcircumflexbelow Ḓ dcircumflexbelow ḓ Emacrongrave Ḕ emacrongrave ḕ Emacronacute Ḗ emacronacute ḗ Ecircumflexbelow Ḙ ecircumflexbelow ḙ Etildebelow Ḛ etildebelow ḛ Ecedillabreve Ḝ ecedillabreve ḝ Fdotaccent Ḟ fdotaccent ḟ Gmacron Ḡ gmacron ḡ Hdotaccent Ḣ hdotaccent ḣ Hdotbelow Ḥ hdotbelow ḥ Hdieresis Ḧ hdieresis ḧ Hcedilla Ḩ hcedilla ḩ Hbrevebelow Ḫ hbrevebelow ḫ Itildebelow Ḭ itildebelow ḭ Idieresisacute Ḯ idieresisacute ḯ Kacute Ḱ kacute ḱ Kdotbelow Ḳ kdotbelow ḳ Klinebelow Ḵ klinebelow ḵ Ldotbelow Ḷ ldotbelow ḷ Ldotbelowmacron Ḹ ldotbelowmacron ḹ Llinebelow Ḻ llinebelow ḻ Lcircumflexbelow Ḽ lcircumflexbelow ḽ Macute Ḿ macute ḿ Mdotaccent Ṁ mdotaccent ṁ Mdotbelow Ṃ mdotbelow ṃ Ndotaccent Ṅ ndotaccent ṅ Ndotbelow Ṇ ndotbelow ṇ Nlinebelow Ṉ nlinebelow ṉ Ncircumflexbelow Ṋ ncircumflexbelow ṋ Otildeacute Ṍ otildeacute ṍ Otildedieresis Ṏ otildedieresis ṏ Omacrongrave Ṑ omacrongrave ṑ Omacronacute Ṓ omacronacute ṓ Pacute Ṕ pacute ṕ Pdotaccent Ṗ pdotaccent ṗ Rdotaccent Ṙ rdotaccent ṙ Rdotbelow Ṛ rdotbelow ṛ Rdotbelowmacron Ṝ rdotbelowmacron ṝ Rlinebelow Ṟ rlinebelow ṟ Sdotaccent Ṡ sdotaccent ṡ Sdotbelow Ṣ sdotbelow ṣ Sacutedotaccent Ṥ sacutedotaccent ṥ Scarondotaccent Ṧ scarondotaccent ṧ Sdotbelowdotaccent Ṩ sdotbelowdotaccent ṩ Tdotaccent Ṫ tdotaccent ṫ Tdotbelow Ṭ tdotbelow ṭ Tlinebelow Ṯ tlinebelow ṯ Tcircumflexbelow Ṱ tcircumflexbelow ṱ Udieresisbelow Ṳ udieresisbelow ṳ Utildebelow Ṵ utildebelow ṵ Ucircumflexbelow Ṷ ucircumflexbelow ṷ Utildeacute Ṹ utildeacute ṹ Umacrondieresis Ṻ umacrondieresis ṻ Vtilde Ṽ vtilde ṽ Vdotbelow Ṿ vdotbelow ṿ Wgrave Ẁ wgrave ẁ Wacute Ẃ wacute ẃ Wdieresis Ẅ wdieresis ẅ Wdotaccent Ẇ wdotaccent ẇ Wdotbelow Ẉ wdotbelow ẉ Xdotaccent Ẋ xdotaccent ẋ Xdieresis Ẍ xdieresis ẍ Ydotaccent Ẏ ydotaccent ẏ Zcircumflex Ẑ zcircumflex ẑ Zdotbelow Ẓ zdotbelow ẓ Zlinebelow Ẕ zlinebelow ẕ hlinebelow ẖ tdieresis ẗ wring ẘ yring ẙ arighthalfring ẚ slongdotaccent ẛ Adotbelow Ạ adotbelow ạ Ahookabove Ả ahookabove ả Acircumflexacute Ấ acircumflexacute ấ Acircumflexgrave Ầ acircumflexgrave ầ Acircumflexhookabove Ẩ acircumflexhookabove ẩ Acircumflextilde Ẫ acircumflextilde ẫ Acircumflexdotbelow Ậ acircumflexdotbelow ậ Abreveacute Ắ abreveacute ắ Abrevegrave Ằ abrevegrave ằ Abrevehookabove Ẳ abrevehookabove ẳ Abrevetilde Ẵ abrevetilde ẵ Abrevedotbelow Ặ abrevedotbelow ặ Edotbelow Ẹ edotbelow ẹ Ehookabove Ẻ ehookabove ẻ Etilde Ẽ etilde ẽ Ecircumflexacute Ế ecircumflexacute ế Ecircumflexgrave Ề ecircumflexgrave ề Ecircumflexhookabove Ể ecircumflexhookabove ể Ecircumflextilde Ễ ecircumflextilde ễ Ecircumflexdotbelow Ệ ecircumflexdotbelow ệ Ihookabove Ỉ ihookabove ỉ Idotbelow Ị idotbelow ị Odotbelow Ọ odotbelow ọ Ohookabove Ỏ ohookabove ỏ Ocircumflexacute Ố ocircumflexacute ố Ocircumflexgrave Ồ ocircumflexgrave ồ Ocircumflexhookabove Ổ ocircumflexhookabove ổ Ocircumflextilde Ỗ ocircumflextilde ỗ Ocircumflexdotbelow Ộ ocircumflexdotbelow ộ Ohornacute Ớ ohornacute ớ Ohorngrave Ờ ohorngrave ờ Ohornhookabove Ở ohornhookabove ở Ohorntilde Ỡ ohorntilde ỡ Ohorndotbelow Ợ ohorndotbelow ợ Udotbelow Ụ udotbelow ụ Uhookabove Ủ uhookabove ủ Uhornacute Ứ uhornacute ứ Uhorngrave Ừ uhorngrave ừ Uhornhookabove Ử uhornhookabove ử Uhorntilde Ữ uhorntilde ữ Uhorndotbelow Ự uhorndotbelow ự Ygrave Ỳ ygrave ỳ Ydotbelow Ỵ ydotbelow ỵ Yhookabove Ỷ yhookabove ỷ Ytilde Ỹ ytilde ỹ";
const CYRILLIC_LETTER_NAMES: &str = "Iocyrillic Ё Djecyrillic Ђ Gjecyrillic Ѓ Ecyrillic Є Dzecyrillic Ѕ Icyrillic І Yicyrillic Ї Jecyrillic Ј Ljecyrillic Љ Njecyrillic Њ Tshecyrillic Ћ Kjecyrillic Ќ Ushortcyrillic Ў Dzhecyrillic Џ Acyrillic А Becyrillic Б Vecyrillic В Gecyrillic Г Decyrillic Д Iecyrillic Е Zhecyrillic Ж Zecyrillic З Iicyrillic И Iishortcyrillic Й Kacyrillic К Elcyrillic Л Emcyrillic М Encyrillic Н Ocyrillic О Pecyrillic П Ercyrillic Р Escyrillic С Tecyrillic Т Ucyrillic У Efcyrillic Ф Khacyrillic Х Tsecyrillic Ц Checyrillic Ч Shacyrillic Ш Shchacyrillic Щ Hardsigncyrillic Ъ Yericyrillic Ы Softsigncyrillic Ь Ereversedcyrillic Э IUcyrillic Ю IAcyrillic Я acyrillic а becyrillic б vecyrillic в gecyrillic г decyrillic д iecyrillic е zhecyrillic ж zecyrillic з iicyrillic и iishortcyrillic й kacyrillic к elcyrillic л emcyrillic м encyrillic н ocyrillic о pecyrillic п ercyrillic р escyrillic с tecyrillic т ucyrillic у efcyrillic ф khacyrillic х tsecyrillic ц checyrillic ч shacyrillic ш shchacyrillic щ hardsigncyrillic ъ yericyrillic ы softsigncyrillic ь ereversedcyrillic э iucyrillic ю iacyrillic я iocyrillic ё djecyrillic ђ gjecyrillic ѓ ecyrillic є dzecyrillic ѕ icyrillic і yicyrillic ї jecyrillic ј ljecyrillic љ njecyrillic њ tshecyrillic ћ kjecyrillic ќ ushortcyrillic ў dzhecyrillic џ Omegacyrillic Ѡ omegacyrillic ѡ Yatcyrillic Ѣ yatcyrillic ѣ Eiotifiedcyrillic Ѥ eiotifiedcyrillic ѥ Yuslittlecyrillic Ѧ yuslittlecyrillic ѧ Yuslittleiotifiedcyrillic Ѩ yuslittleiotifiedcyrillic ѩ Yusbigcyrillic Ѫ yusbigcyrillic ѫ Yusbigiotifiedcyrillic Ѭ yusbigiotifiedcyrillic ѭ Ksicyrillic Ѯ ksicyrillic ѯ Psicyrillic Ѱ psicyrillic ѱ Fitacyrillic Ѳ fitacyrillic ѳ Izhitsacyrillic Ѵ izhitsacyrillic ѵ Izhitsadblgravecyrillic Ѷ izhitsadblgravecyrillic ѷ Ukcyrillic Ѹ ukcyrillic ѹ Omegaroundcyrillic Ѻ omegaroundcyrillic ѻ Omegatitlocyrillic Ѽ omegatitlocyrillic ѽ Otcyrillic Ѿ otcyrillic ѿ Koppacyrillic Ҁ koppacyrillic ҁ thousandcyrillic ҂ titlocyrilliccmb \u{483} palatalizationcyrilliccmb \u{484} dasiapneumatacyrilliccmb \u{485} psilipneumatacyrilliccmb \u{486} Gheupturncyrillic Ґ gheupturncyrillic ґ Ghestrokecyrillic Ғ ghestrokecyrillic ғ Ghemiddlehookcyrillic Ҕ ghemiddlehookcyrillic ҕ Zhedescendercyrillic Җ zhedescendercyrillic җ Zedescendercyrillic Ҙ zedescendercyrillic ҙ Kadescendercyrillic Қ kadescendercyrillic қ Kaverticalstrokecyrillic Ҝ kaverticalstrokecyrillic ҝ Kastrokecyrillic Ҟ kastrokecyrillic ҟ Kabashkircyrillic Ҡ kabashkircyrillic ҡ Endescendercyrillic Ң endescendercyrillic ң Enghecyrillic Ҥ enghecyrillic ҥ Pemiddlehookcyrillic Ҧ pemiddlehookcyrillic ҧ Haabkhasiancyrillic Ҩ haabkhasiancyrillic ҩ Esdescendercyrillic Ҫ esdescendercyrillic ҫ Tedescendercyrillic Ҭ tedescendercyrillic ҭ Ustraightcyrillic Ү ustraightcyrillic ү Ustraightstrokecyrillic Ұ ustraightstrokecyrillic ұ Hadescendercyrillic Ҳ hadescendercyrillic ҳ Tetsecyrillic Ҵ tetsecyrillic ҵ Chedescendercyrillic Ҷ chedescendercyrillic ҷ Cheverticalstrokecyrillic Ҹ cheverticalstrokecyrillic ҹ Shhacyrillic Һ shhacyrillic һ Cheabkhasiancyrillic Ҽ cheabkhasiancyrillic ҽ Chedescenderabkhasiancyrillic Ҿ chedescenderabkhasiancyrillic ҿ palochkacyrillic Ӏ Zhebrevecyrillic Ӂ zhebrevecyrillic ӂ Kahookcyrillic Ӄ kahookcyrillic ӄ Enhookcyrillic Ӈ enhookcyrillic ӈ Chekhakassiancyrillic Ӌ chekhakassiancyrillic ӌ Abrevecyrillic Ӑ abrevecyrillic ӑ Adieresiscyrillic Ӓ adieresiscyrillic ӓ Aiecyrillic Ӕ aiecyrillic ӕ Iebrevecyrillic Ӗ iebrevecyrillic ӗ Schwacyrillic Ә schwacyrillic ә Schwadieresiscyrillic Ӛ schwadieresiscyrillic ӛ Zhedieresiscyrillic Ӝ zhedieresiscyrillic ӝ Zedieresiscyrillic Ӟ zedieresiscyrillic ӟ Dzeabkhasiancyrillic Ӡ dzeabkhasiancyrillic ӡ Imacroncyrillic Ӣ imacroncyrillic ӣ Idieresiscyrillic Ӥ idieresiscyrillic ӥ Odieresiscyrillic Ӧ odieresiscyrillic ӧ Obarredcyrillic Ө obarredcyrillic ө Obarreddieresiscyrillic Ӫ obarreddieresiscyrillic ӫ Umacroncyrillic Ӯ umacroncyrillic ӯ Udieresiscyrillic Ӱ udieresiscyrillic ӱ Uhungarumlautcyrillic Ӳ uhungarumlautcyrillic ӳ Chedieresiscyrillic Ӵ chedieresiscyrillic ӵ Yerudieresiscyrillic Ӹ yerudieresiscyrillic ӹ";
const PUNCTUATION_AND_MONEY: &str = "afii57929 ʼ afii64937 ʽ enspace \u{2002} zerowidthspace \u{200B} afii61664 \u{200C} zerowidthnonjoiner \u{200C} afii301 \u{200D} afii299 \u{200E} afii300 \u{200F} hyphentwo \u{2010} figuredash \u{2012} afii00208 \u{2015} horizontalbar \u{2015} dblverticalbar \u{2016} dbllowline \u{2017} underscoredbl \u{2017} quoteleftreversed \u{201B} quotereversed \u{201B} onedotenleader \u{2024} twodotenleader \u{2025} twodotleader \u{2025} afii61573 \u{202C} afii61574 \u{202D} afii61575 \u{202E} primereversed \u{2035} referencemark \u{203B} exclamdbl \u{203C} overline \u{203E} asterism \u{2042} zerosuperior ⁰ foursuperior ⁴ fivesuperior ⁵ sixsuperior ⁶ sevensuperior ⁷ eightsuperior ⁸ ninesuperior ⁹ plussuperior ⁺ equalsuperior ⁼ parenleftsuperior \u{207D} parenrightsuperior \u{207E} nsuperior ⁿ zeroinferior ₀ oneinferior ₁ twoinferior ₂ threeinferior ₃ fourinferior ₄ fiveinferior ₅ sixinferior ₆ seveninferior ₇ eightinferior ₈ nineinferior ₉ parenleftinferior \u{208D} parenrightinferior \u{208E} colonmonetary ₡ colonsign ₡ cruzeiro ₢ afii08941 ₤ lira ₤ peseta ₧ won ₩ afii57636 ₪ newsheqelsign ₪ sheqel ₪ sheqelhebrew ₪ dong ₫ euro € centigrade ℃ afii61248 ℅ careof ℅ fahrenheit ℉ afii61289 ℓ lsquare ℓ numero № prescription ℞ telephone ℡ Ohm Ω angstrom Å estimated ℮ onethird ⅓ twothirds ⅔ oneeighth ⅛ threeeighths ⅜ fiveeighths ⅝ seveneighths ⅞";
const ARROWS_AND_MATH: &str = "Oneroman Ⅰ Tworoman Ⅱ Threeroman Ⅲ Fourroman Ⅳ Fiveroman Ⅴ Sixroman Ⅵ Sevenroman Ⅶ Eightroman Ⅷ Nineroman Ⅸ Tenroman Ⅹ Elevenroman Ⅺ Twelveroman Ⅻ oneroman ⅰ tworoman ⅱ threeroman ⅲ fourroman ⅳ fiveroman ⅴ sixroman ⅵ sevenroman ⅶ eightroman ⅷ nineroman ⅸ tenroman ⅹ elevenroman ⅺ twelveroman ⅻ arrowupdn ↕ arrowupleft ↖ arrowupright ↗ arrowdownright ↘ arrowdownleft ↙ arrowupdnbse ↨ arrowupdownbase ↨ carriagereturn ↵ harpoonleftbarbup ↼ harpoonrightbarbup ⇀ arrowrightoverleft ⇄ arrowupleftofdown ⇅ arrowleftoverright ⇆ arrowleftdblstroke ⇍ arrowrightdblstroke ⇏ arrowleftdbl ⇐ dblarrowright ⇒ dblarrowleft ⇔ pageup ⇞ pagedown ⇟ arrowdashleft ⇠ arrowdashup ⇡ arrowdashright ⇢ arrowdashdown ⇣ arrowtableft ⇤ arrowtabright ⇥ arrowleftwhite ⇦ arrowupwhite ⇧ arrowrightwhite ⇨ arrowdownwhite ⇩ capslock ⇪ forall ∀ thereexists ∃ increment ∆ nabla ∇ notelementof ∉ notcontains ∌ minusplus ∓ divisionslash ∕ bulletoperator ∙ orthogonal ∟ rightangle ∟ divides ∣ parallel ∥ notparallel ∦ dblintegral ∬ contourintegral ∮ because ∵ ratio ∶ proportion ∷ tildeoperator ∼ reversedtilde ∽ asymptoticallyequal ≃ approximatelyequal ≅ allequal ≌ approaches ≐ geometricallyequal ≑ approxequalorimage ≒ imageorapproximatelyequal ≓ notidentical ≢ lessoverequal ≦ greateroverequal ≧ muchless ≪ muchgreater ≫ notless ≮ notgreater ≯ notlessnorequal ≰ notgreaternorequal ≱ lessorequivalent ≲ greaterorequivalent ≳ lessorgreater ≶ greaterorless ≷ notgreaternorless ≹ precedes ≺ succeeds ≻ notprecedes ⊀ notsucceeds ⊁ subset ⊂ superset ⊃ notsuperset ⊅ subsetorequal ⊆ supersetorequal ⊇ subsetnotequal ⊊ supersetnotequal ⊋ pluscircle ⊕ minuscircle ⊖ timescircle ⊗ circleot ⊙ tackleft ⊣ tackdown ⊤ righttriangle ⊿ curlyor ⋎ curlyand ⋏ lessequalorgreater ⋚ greaterequalorless ⋛ ellipsisvertical ⋮";
const BOXES_AND_SIGNS: &str = "house ⌂ control ⌃ projective ⌅ logicalnotreversed ⌐ revlogicalnot ⌐ arc ⌒ propellor ⌘ integraltop ⌠ integraltp ⌠ integralbottom ⌡ integralbt ⌡ option ⌥ deleteright ⌦ clear ⌧ deleteleft ⌫ blank ␣ onecircle ① twocircle ② threecircle ③ fourcircle ④ fivecircle ⑤ sixcircle ⑥ sevencircle ⑦ eightcircle ⑧ ninecircle ⑨ tencircle ⑩ elevencircle ⑪ twelvecircle ⑫ thirteencircle ⑬ fourteencircle ⑭ fifteencircle ⑮ sixteencircle ⑯ seventeencircle ⑰ eighteencircle ⑱ nineteencircle ⑲ twentycircle ⑳ oneparen ⑴ twoparen ⑵ threeparen ⑶ fourparen ⑷ fiveparen ⑸ sixparen ⑹ sevenparen ⑺ eightparen ⑻ nineparen ⑼ tenparen ⑽ elevenparen ⑾ twelveparen ⑿ thirteenparen ⒀ fourteenparen ⒁ fifteenparen ⒂ sixteenparen ⒃ seventeenparen ⒄ eighteenparen ⒅ nineteenparen ⒆ twentyparen ⒇ oneperiod ⒈ twoperiod ⒉ threeperiod ⒊ fourperiod ⒋ fiveperiod ⒌ sixperiod ⒍ sevenperiod ⒎ eightperiod ⒏ nineperiod ⒐ tenperiod ⒑ elevenperiod ⒒ twelveperiod ⒓ thirteenperiod ⒔ fourteenperiod ⒕ fifteenperiod ⒖ sixteenperiod ⒗ seventeenperiod ⒘ eighteenperiod ⒙ nineteenperiod ⒚ twentyperiod ⒛ aparen ⒜ bparen ⒝ cparen ⒞ dparen ⒟ eparen ⒠ fparen ⒡ gparen ⒢ hparen ⒣ iparen ⒤ jparen ⒥ kparen ⒦ lparen ⒧ mparen ⒨ nparen ⒩ oparen ⒪ pparen ⒫ qparen ⒬ rparen ⒭ sparen ⒮ tparen ⒯ uparen ⒰ vparen ⒱ wparen ⒲ xparen ⒳ yparen ⒴ zparen ⒵ Acircle Ⓐ Bcircle Ⓑ Ccircle Ⓒ Dcircle Ⓓ Ecircle Ⓔ Fcircle Ⓕ Gcircle Ⓖ Hcircle Ⓗ Icircle Ⓘ Jcircle Ⓙ Kcircle Ⓚ Lcircle Ⓛ Mcircle Ⓜ Ncircle Ⓝ Ocircle Ⓞ Pcircle Ⓟ Qcircle Ⓠ Rcircle Ⓡ Scircle Ⓢ Tcircle Ⓣ Ucircle Ⓤ Vcircle Ⓥ Wcircle Ⓦ Xcircle Ⓧ Ycircle Ⓨ Zcircle Ⓩ acircle ⓐ bcircle ⓑ ccircle ⓒ dcircle ⓓ ecircle ⓔ fcircle ⓕ gcircle ⓖ hcircle ⓗ icircle ⓘ jcircle ⓙ kcircle ⓚ lcircle ⓛ mcircle ⓜ ncircle ⓝ ocircle ⓞ pcircle ⓟ qcircle ⓠ rcircle ⓡ scircle ⓢ tcircle ⓣ ucircle ⓤ vcircle ⓥ wcircle ⓦ xcircle ⓧ ycircle ⓨ zcircle ⓩ SF100000 ─ SF110000 │ SF010000 ┌ SF030000 ┐ SF020000 └ SF040000 ┘ SF080000 ├ SF090000 ┤ SF060000 ┬ SF070000 ┴ SF050000 ┼ SF430000 ═ SF240000 ║ SF510000 ╒ SF520000 ╓ SF390000 ╔ SF220000 ╕ SF210000 ╖ SF250000 ╗ SF500000 ╘ SF490000 ╙ SF380000 ╚ SF280000 ╛ SF270000 ╜ SF260000 ╝ SF360000 ╞ SF370000 ╟ SF420000 ╠ SF190000 ╡ SF200000 ╢ SF230000 ╣ SF470000 ╤ SF480000 ╥ SF410000 ╦ SF450000 ╧ SF460000 ╨ SF400000 ╩ SF540000 ╪ SF530000 ╫ SF440000 ╬ upblock ▀ dnblock ▄ block █ lfblock ▌ rtblock ▐ ltshade ░ shadelight ░ shade ▒ shademedium ▒ dkshade ▓ shadedark ▓ blacksquare ■ H22073 □ whitesquare □ squarewhitewithsmallblack ▣ squarehorizontalfill ▤ squareverticalfill ▥ squareorthogonalcrosshatchfill ▦ squareupperlefttolowerrightfill ▧ squareupperrighttolowerleftfill ▨ squarediagonalcrosshatchfill ▩ H18543 ▪ blacksmallsquare ▪ H18551 ▫ whitesmallsquare ▫ blackrectangle ▬ filledrect ▬ blackuppointingtriangle ▲ triagup ▲ whiteuppointingtriangle △ blackuppointingsmalltriangle ▴ whiteuppointingsmalltriangle ▵ blackrightpointingtriangle ▶ whiterightpointingtriangle ▷ whiterightpointingsmalltriangle ▹ blackrightpointingpointer ► triagrt ► blackdownpointingtriangle ▼ triagdn ▼ whitedownpointingtriangle ▽ whitedownpointingsmalltriangle ▿ blackleftpointingtriangle ◀ whiteleftpointingtriangle ◁ whiteleftpointingsmalltriangle ◃ blackleftpointingpointer ◄ triaglf ◄ blackdiamond ◆ whitediamond ◇ whitediamondcontainingblacksmalldiamond ◈ fisheye ◉ circle ○ whitecircle ○ dottedcircle ◌ bullseye ◎ blackcircle ● circlewithlefthalfblack ◐ circlewithrighthalfblack ◑ bulletinverse ◘ invbullet ◘ invcircle ◙ whitecircleinverse ◙ blacklowerrighttriangle ◢ blacklowerlefttriangle ◣ blackupperlefttriangle ◤ blackupperrighttriangle ◥ whitebullet ◦ largecircle ◯ blackstar ★ whitestar ☆ telephoneblack ☎ whitetelephone ☏ pointingindexleftwhite ☜ pointingindexupwhite ☝ pointingindexrightwhite ☞ pointingindexdownwhite ☟ yinyang ☯ smileface ☺ whitesmilingface ☺ blacksmilingface ☻ invsmileface ☻ compass ☼ sun ☼ female ♀ venus ♀ earth ♁ male ♂ mars ♂ spadesuitblack ♠ heartsuitwhite ♡ diamondsuitwhite ♢ clubsuitblack ♣ spadesuitwhite ♤ heartsuitblack ♥ clubsuitwhite ♧ hotsprings ♨ quarternote ♩ musicalnote ♪ eighthnotebeamed ♫ musicalnotedbl ♫ beamedsixteenthnotes ♬ musicflatsign ♭ musicsharpsign ♯ onecircleinversesansserif ➊ twocircleinversesansserif ➋ threecircleinversesansserif ➌ fourcircleinversesansserif ➍ fivecircleinversesansserif ➎ sixcircleinversesansserif ➏ sevencircleinversesansserif ➐ eightcircleinversesansserif ➑ ninecircleinversesansserif ➒ arrowrightheavy ➞";
const HEBREW_NAMES: &str = "etnahtafoukhhebrew \u{591} etnahtafoukhlefthebrew \u{591} etnahtahebrew \u{591} etnahtalefthebrew \u{591} segoltahebrew \u{592} shalshelethebrew \u{593} zaqefqatanhebrew \u{594} zaqefgadolhebrew \u{595} tipehahebrew \u{596} tipehalefthebrew \u{596} reviahebrew \u{597} reviamugrashhebrew \u{597} zarqahebrew \u{598} pashtahebrew \u{599} yetivhebrew \u{59A} tevirhebrew \u{59B} tevirlefthebrew \u{59B} gereshaccenthebrew \u{59C} gereshmuqdamhebrew \u{59D} gershayimaccenthebrew \u{59E} qarneyparahebrew \u{59F} telishagedolahebrew \u{5A0} pazerhebrew \u{5A1} munahhebrew \u{5A3} munahlefthebrew \u{5A3} mahapakhhebrew \u{5A4} mahapakhlefthebrew \u{5A4} merkhahebrew \u{5A5} merkhalefthebrew \u{5A5} merkhakefulahebrew \u{5A6} merkhakefulalefthebrew \u{5A6} dargahebrew \u{5A7} dargalefthebrew \u{5A7} qadmahebrew \u{5A8} telishaqetanahebrew \u{5A9} yerahbenyomohebrew \u{5AA} yerahbenyomolefthebrew \u{5AA} olehebrew \u{5AB} iluyhebrew \u{5AC} dehihebrew \u{5AD} zinorhebrew \u{5AE} masoracirclehebrew \u{5AF} sheva \u{5B0} sheva115 \u{5B0} sheva15 \u{5B0} sheva22 \u{5B0} sheva2e \u{5B0} shevahebrew \u{5B0} shevanarrowhebrew \u{5B0} shevaquarterhebrew \u{5B0} shevawidehebrew \u{5B0} hatafsegol \u{5B1} hatafsegol17 \u{5B1} hatafsegol24 \u{5B1} hatafsegol30 \u{5B1} hatafsegolhebrew \u{5B1} hatafsegolnarrowhebrew \u{5B1} hatafsegolquarterhebrew \u{5B1} hatafsegolwidehebrew \u{5B1} hatafpatah \u{5B2} hatafpatah16 \u{5B2} hatafpatah23 \u{5B2} hatafpatah2f \u{5B2} hatafpatahhebrew \u{5B2} hatafpatahnarrowhebrew \u{5B2} hatafpatahquarterhebrew \u{5B2} hatafpatahwidehebrew \u{5B2} hatafqamats \u{5B3} hatafqamats1b \u{5B3} hatafqamats28 \u{5B3} hatafqamats34 \u{5B3} hatafqamatshebrew \u{5B3} hatafqamatsnarrowhebrew \u{5B3} hatafqamatsquarterhebrew \u{5B3} hatafqamatswidehebrew \u{5B3} hiriq \u{5B4} hiriq14 \u{5B4} hiriq21 \u{5B4} hiriq2d \u{5B4} hiriqhebrew \u{5B4} hiriqnarrowhebrew \u{5B4} hiriqquarterhebrew \u{5B4} hiriqwidehebrew \u{5B4} tsere \u{5B5} tsere12 \u{5B5} tsere1e \u{5B5} tsere2b \u{5B5} tserehebrew \u{5B5} tserenarrowhebrew \u{5B5} tserequarterhebrew \u{5B5} tserewidehebrew \u{5B5} segol \u{5B6} segol13 \u{5B6} segol1f \u{5B6} segol2c \u{5B6} segolhebrew \u{5B6} segolnarrowhebrew \u{5B6} segolquarterhebrew \u{5B6} segolwidehebrew \u{5B6} patah \u{5B7} patah11 \u{5B7} patah1d \u{5B7} patah2a \u{5B7} patahhebrew \u{5B7} patahnarrowhebrew \u{5B7} patahquarterhebrew \u{5B7} patahwidehebrew \u{5B7} qamats \u{5B8} qamats10 \u{5B8} qamats1a \u{5B8} qamats1c \u{5B8} qamats27 \u{5B8} qamats29 \u{5B8} qamats33 \u{5B8} qamatsde \u{5B8} qamatshebrew \u{5B8} qamatsnarrowhebrew \u{5B8} qamatsqatanhebrew \u{5B8} qamatsqatannarrowhebrew \u{5B8} qamatsqatanquarterhebrew \u{5B8} qamatsqatanwidehebrew \u{5B8} qamatsquarterhebrew \u{5B8} qamatswidehebrew \u{5B8} holam \u{5B9} holam19 \u{5B9} holam26 \u{5B9} holam32 \u{5B9} holamhebrew \u{5B9} holamnarrowhebrew \u{5B9} holamquarterhebrew \u{5B9} holamwidehebrew \u{5B9} qubuts \u{5BB} qubuts18 \u{5BB} qubuts25 \u{5BB} qubuts31 \u{5BB} qubutshebrew \u{5BB} qubutsnarrowhebrew \u{5BB} qubutsquarterhebrew \u{5BB} qubutswidehebrew \u{5BB} dagesh \u{5BC} dageshhebrew \u{5BC} siluqhebrew \u{5BD} siluqlefthebrew \u{5BD} maqafhebrew \u{5BE} rafe \u{5BF} rafehebrew \u{5BF} paseqhebrew \u{5C0} shindothebrew \u{5C1} sindothebrew \u{5C2} sofpasuqhebrew \u{5C3} upperdothebrew \u{5C4} alef א alefhebrew א bet ב bethebrew ב gimel ג gimelhebrew ג dalet ד dalethebrew ד he ה hehebrew ה vav ו vavhebrew ו zayin ז zayinhebrew ז het ח hethebrew ח tet ט tethebrew ט yod י yodhebrew י finalkaf ך finalkafhebrew ך kaf כ kafhebrew כ lamed ל lamedhebrew ל finalmem ם finalmemhebrew ם mem מ memhebrew מ finalnun ן finalnunhebrew ן nun נ nunhebrew נ samekh ס samekhhebrew ס ayin ע ayinhebrew ע finalpe ף finalpehebrew ף pe פ pehebrew פ finaltsadi ץ finaltsadihebrew ץ tsadi צ tsadihebrew צ qof ק qofhebrew ק resh ר reshhebrew ר shin ש shinhebrew ש tav ת tavhebrew ת vavvavhebrew װ vavyodhebrew ױ yodyodhebrew ײ gereshhebrew \u{5F3} gershayimhebrew \u{5F4} doubleyodpatah ײַ doubleyodpatahhebrew ײַ yodyodpatahhebrew ײַ ayinaltonehebrew ﬠ shinshindot שׁ shinshindothebrew שׁ shinsindot שׂ shinsindothebrew שׂ shindageshshindot שּׁ shindageshshindothebrew שּׁ shindageshsindot שּׂ shindageshsindothebrew שּׂ alefpatahhebrew אַ alefqamatshebrew אָ alefdageshhebrew אּ betdagesh בּ betdageshhebrew בּ gimeldagesh גּ gimeldageshhebrew גּ daletdagesh דּ daletdageshhebrew דּ hedagesh הּ hedageshhebrew הּ vavdagesh וּ vavdagesh65 וּ vavdageshhebrew וּ zayindagesh זּ zayindageshhebrew זּ tetdagesh טּ tetdageshhebrew טּ yoddagesh יּ yoddageshhebrew יּ finalkafdagesh ךּ finalkafdageshhebrew ךּ kafdagesh כּ kafdageshhebrew כּ lameddagesh לּ lameddageshhebrew לּ memdagesh מּ memdageshhebrew מּ nundagesh נּ nundageshhebrew נּ samekhdagesh סּ samekhdageshhebrew סּ pefinaldageshhebrew ףּ pedagesh פּ pedageshhebrew פּ tsadidagesh צּ tsadidageshhebrew צּ qofdagesh קּ qofdageshhebrew קּ reshdageshhebrew רּ shindagesh שּ shindageshhebrew שּ tavdages תּ tavdagesh תּ tavdageshhebrew תּ vavholam וֹ vavholamhebrew וֹ betrafehebrew בֿ kafrafehebrew כֿ perafehebrew פֿ aleflamedhebrew ﭏ";
const ARABIC_NAMES: &str = "commaarabic \u{60C} semicolonarabic \u{61B} questionarabic \u{61F} hamzaarabic ء hamzalowarabic ء alefmaddaabovearabic آ alefhamzaabovearabic أ wawhamzaabovearabic ؤ alefhamzabelowarabic إ yehhamzaabovearabic ئ alefarabic ا beharabic ب tehmarbutaarabic ة teharabic ت theharabic ث jeemarabic ج haharabic ح khaharabic خ dalarabic د thalarabic ذ reharabic ر zainarabic ز seenarabic س sheenarabic ش sadarabic ص dadarabic ض taharabic ط zaharabic ظ ainarabic ع ghainarabic غ kashidaautoarabic ـ kashidaautonosidebearingarabic ـ tatweelarabic ـ feharabic ف qafarabic ق kafarabic ك lamarabic ل meemarabic م noonarabic ن heharabic ه wawarabic و alefmaksuraarabic ى yeharabic ي fathatanarabic \u{64B} dammatanaltonearabic \u{64C} dammatanarabic \u{64C} kasratanarabic \u{64D} fathaarabic \u{64E} fathalowarabic \u{64E} dammaarabic \u{64F} dammalowarabic \u{64F} kasraarabic \u{650} shaddaarabic \u{651} sukunarabic \u{652} zeroarabic ٠ zerohackarabic ٠ onearabic ١ onehackarabic ١ twoarabic ٢ twohackarabic ٢ threearabic ٣ threehackarabic ٣ fourarabic ٤ fourhackarabic ٤ fivearabic ٥ fivehackarabic ٥ sixarabic ٦ sixhackarabic ٦ sevenarabic ٧ sevenhackarabic ٧ eightarabic ٨ eighthackarabic ٨ ninearabic ٩ ninehackarabic ٩ percentarabic \u{66A} decimalseparatorarabic \u{66B} decimalseparatorpersian \u{66B} thousandsseparatorarabic \u{66C} thousandsseparatorpersian \u{66C} asteriskaltonearabic \u{66D} asteriskarabic \u{66D} tteharabic ٹ peharabic پ tcheharabic چ ddalarabic ڈ rreharabic ڑ jeharabic ژ veharabic ڤ gafarabic گ noonghunnaarabic ں haaltonearabic ہ hehaltonearabic ہ yehthreedotsbelowarabic ۑ yehbarreearabic ے zeropersian ۰ onepersian ۱ twopersian ۲ threepersian ۳ fourpersian ۴ fivepersian ۵ sixpersian ۶ sevenpersian ۷ eightpersian ۸ ninepersian ۹ pehfinalarabic ﭗ pehinitialarabic ﭘ pehmedialarabic ﭙ ttehfinalarabic ﭧ ttehinitialarabic ﭨ ttehmedialarabic ﭩ vehfinalarabic ﭫ vehinitialarabic ﭬ vehmedialarabic ﭭ tchehfinalarabic ﭻ tchehinitialarabic ﭼ tchehmedialarabic ﭽ ddalfinalarabic ﮉ jehfinalarabic ﮋ rrehfinalarabic ﮍ gaffinalarabic ﮓ gafinitialarabic ﮔ gafmedialarabic ﮕ noonghunnafinalarabic ﮟ hehhamzaaboveisolatedarabic ﮤ hehhamzaabovefinalarabic ﮥ hehfinalaltonearabic ﮧ hehinitialaltonearabic ﮨ hehmedialaltonearabic ﮩ yehbarreefinalarabic ﮯ behmeemisolatedarabic ﰈ tehjeemisolatedarabic ﰋ tehhahisolatedarabic ﰌ tehmeemisolatedarabic ﰎ meemmeemisolatedarabic ﱈ noonjeemisolatedarabic ﱋ noonmeemisolatedarabic ﱎ yehmeemisolatedarabic ﱘ shaddadammatanarabic ﱞ shaddakasratanarabic ﱟ shaddafathaarabic ﱠ shaddadammaarabic ﱡ shaddakasraarabic ﱢ behnoonfinalarabic ﱭ tehnoonfinalarabic ﱳ noonnoonfinalarabic ﲍ yehnoonfinalarabic ﲔ behmeeminitialarabic ﲟ tehjeeminitialarabic ﲡ tehhahinitialarabic ﲢ tehmeeminitialarabic ﲤ lamjeeminitialarabic ﳉ lamhahinitialarabic ﳊ lamkhahinitialarabic ﳋ lammeeminitialarabic ﳌ meemmeeminitialarabic ﳑ noonjeeminitialarabic ﳒ noonmeeminitialarabic ﳕ yehmeeminitialarabic ﳝ parenleftaltonearabic \u{FD3E} parenrightaltonearabic \u{FD3F} lammeemhahinitialarabic ﶈ lamlamhehisolatedarabic ﷲ sallallahoualayhewasallamarabic ﷺ alefmaddaabovefinalarabic ﺂ alefhamzaabovefinalarabic ﺄ wawhamzaabovefinalarabic ﺆ alefhamzabelowfinalarabic ﺈ yehhamzaabovefinalarabic ﺊ yehhamzaaboveinitialarabic ﺋ yehhamzaabovemedialarabic ﺌ aleffinalarabic ﺎ behfinalarabic ﺐ behinitialarabic ﺑ behmedialarabic ﺒ tehmarbutafinalarabic ﺔ tehfinalarabic ﺖ tehinitialarabic ﺗ tehmedialarabic ﺘ thehfinalarabic ﺚ thehinitialarabic ﺛ thehmedialarabic ﺜ jeemfinalarabic ﺞ jeeminitialarabic ﺟ jeemmedialarabic ﺠ hahfinalarabic ﺢ hahinitialarabic ﺣ hahmedialarabic ﺤ khahfinalarabic ﺦ khahinitialarabic ﺧ khahmedialarabic ﺨ dalfinalarabic ﺪ thalfinalarabic ﺬ rehfinalarabic ﺮ zainfinalarabic ﺰ seenfinalarabic ﺲ seeninitialarabic ﺳ seenmedialarabic ﺴ sheenfinalarabic ﺶ sheeninitialarabic ﺷ sheenmedialarabic ﺸ sadfinalarabic ﺺ sadinitialarabic ﺻ sadmedialarabic ﺼ dadfinalarabic ﺾ dadinitialarabic ﺿ dadmedialarabic ﻀ tahfinalarabic ﻂ tahinitialarabic ﻃ tahmedialarabic ﻄ zahfinalarabic ﻆ zahinitialarabic ﻇ zahmedialarabic ﻈ ainfinalarabic ﻊ aininitialarabic ﻋ ainmedialarabic ﻌ ghainfinalarabic ﻎ ghaininitialarabic ﻏ ghainmedialarabic ﻐ fehfinalarabic ﻒ fehinitialarabic ﻓ fehmedialarabic ﻔ qaffinalarabic ﻖ qafinitialarabic ﻗ qafmedialarabic ﻘ kaffinalarabic ﻚ kafinitialarabic ﻛ kafmedialarabic ﻜ lamfinalarabic ﻞ laminitialarabic ﻟ lammedialarabic ﻠ meemfinalarabic ﻢ meeminitialarabic ﻣ meemmedialarabic ﻤ noonfinalarabic ﻦ nooninitialarabic ﻧ noonmedialarabic ﻨ hehfinalalttwoarabic ﻪ hehfinalarabic ﻪ hehinitialarabic ﻫ hehmedialarabic ﻬ wawfinalarabic ﻮ alefmaksurafinalarabic ﻰ yehfinalarabic ﻲ alefmaksurainitialarabic ﻳ yehinitialarabic ﻳ alefmaksuramedialarabic ﻴ yehmedialarabic ﻴ lamalefmaddaaboveisolatedarabic ﻵ lamalefmaddaabovefinalarabic ﻶ lamalefhamzaaboveisolatedarabic ﻷ lamalefhamzaabovefinalarabic ﻸ lamalefhamzabelowisolatedarabic ﻹ lamalefhamzabelowfinalarabic ﻺ lamalefisolatedarabic ﻻ lamaleffinalarabic ﻼ";
const THAI_NAMES: &str = "kokaithai ก khokhaithai ข khokhuatthai ฃ khokhwaithai ค khokhonthai ฅ khorakhangthai ฆ ngonguthai ง chochanthai จ chochingthai ฉ chochangthai ช sosothai ซ chochoethai ฌ yoyingthai ญ dochadathai ฎ topatakthai ฏ thothanthai ฐ thonangmonthothai ฑ thophuthaothai ฒ nonenthai ณ dodekthai ด totaothai ต thothungthai ถ thothahanthai ท thothongthai ธ nonuthai น bobaimaithai บ poplathai ป phophungthai ผ fofathai ฝ phophanthai พ fofanthai ฟ phosamphaothai ภ momathai ม yoyakthai ย roruathai ร ruthai ฤ lolingthai ล luthai ฦ wowaenthai ว sosalathai ศ sorusithai ษ sosuathai ส hohipthai ห lochulathai ฬ oangthai อ honokhukthai ฮ paiyannoithai ฯ saraathai ะ maihanakatthai \u{E31} saraaathai า saraamthai ำ saraithai \u{E34} saraiithai \u{E35} sarauethai \u{E36} saraueethai \u{E37} sarauthai \u{E38} sarauuthai \u{E39} phinthuthai \u{E3A} bahtthai ฿ saraethai เ saraaethai แ saraothai โ saraaimaimuanthai ใ saraaimaimalaithai ไ lakkhangyaothai ๅ maiyamokthai ๆ maitaikhuthai \u{E47} maiekthai \u{E48} maithothai \u{E49} maitrithai \u{E4A} maichattawathai \u{E4B} thanthakhatthai \u{E4C} nikhahitthai \u{E4D} yamakkanthai \u{E4E} fongmanthai \u{E4F} zerothai ๐ onethai ๑ twothai ๒ threethai ๓ fourthai ๔ fivethai ๕ sixthai ๖ seventhai ๗ eightthai ๘ ninethai ๙ angkhankhuthai \u{E5A} khomutthai \u{E5B}";
const KANA_NAMES: &str = "asmallhiragana ぁ ahiragana あ ismallhiragana ぃ ihiragana い usmallhiragana ぅ uhiragana う esmallhiragana ぇ ehiragana え osmallhiragana ぉ ohiragana お kahiragana か gahiragana が kihiragana き gihiragana ぎ kuhiragana く guhiragana ぐ kehiragana け gehiragana げ kohiragana こ gohiragana ご sahiragana さ zahiragana ざ sihiragana し zihiragana じ suhiragana す zuhiragana ず sehiragana せ zehiragana ぜ sohiragana そ zohiragana ぞ tahiragana た dahiragana だ tihiragana ち dihiragana ぢ tusmallhiragana っ tuhiragana つ duhiragana づ tehiragana て dehiragana で tohiragana と dohiragana ど nahiragana な nihiragana に nuhiragana ぬ nehiragana ね nohiragana の hahiragana は bahiragana ば pahiragana ぱ hihiragana ひ bihiragana び pihiragana ぴ huhiragana ふ buhiragana ぶ puhiragana ぷ hehiragana へ behiragana べ pehiragana ぺ hohiragana ほ bohiragana ぼ pohiragana ぽ mahiragana ま mihiragana み muhiragana む mehiragana め mohiragana も yasmallhiragana ゃ yahiragana や yusmallhiragana ゅ yuhiragana ゆ yosmallhiragana ょ yohiragana よ rahiragana ら rihiragana り ruhiragana る rehiragana れ rohiragana ろ wasmallhiragana ゎ wahiragana わ wihiragana ゐ wehiragana ゑ wohiragana を nhiragana ん vuhiragana ゔ voicedmarkkana ゛ semivoicedmarkkana ゜ iterationhiragana ゝ voicediterationhiragana ゞ asmallkatakana ァ akatakana ア ismallkatakana ィ ikatakana イ usmallkatakana ゥ ukatakana ウ esmallkatakana ェ ekatakana エ osmallkatakana ォ okatakana オ kakatakana カ gakatakana ガ kikatakana キ gikatakana ギ kukatakana ク gukatakana グ kekatakana ケ gekatakana ゲ kokatakana コ gokatakana ゴ sakatakana サ zakatakana ザ sikatakana シ zikatakana ジ sukatakana ス zukatakana ズ sekatakana セ zekatakana ゼ sokatakana ソ zokatakana ゾ takatakana タ dakatakana ダ tikatakana チ dikatakana ヂ tusmallkatakana ッ tukatakana ツ dukatakana ヅ tekatakana テ dekatakana デ tokatakana ト dokatakana ド nakatakana ナ nikatakana ニ nukatakana ヌ nekatakana ネ nokatakana ノ hakatakana ハ bakatakana バ pakatakana パ hikatakana ヒ bikatakana ビ pikatakana ピ hukatakana フ bukatakana ブ pukatakana プ hekatakana ヘ bekatakana ベ pekatakana ペ hokatakana ホ bokatakana ボ pokatakana ポ makatakana マ mikatakana ミ mukatakana ム mekatakana メ mokatakana モ yasmallkatakana ャ yakatakana ヤ yusmallkatakana ュ yukatakana ユ yosmallkatakana ョ yokatakana ヨ rakatakana ラ rikatakana リ rukatakana ル rekatakana レ rokatakana ロ wasmallkatakana ヮ wakatakana ワ wikatakana ヰ wekatakana ヱ wokatakana ヲ nkatakana ン vukatakana ヴ kasmallkatakana ヵ kesmallkatakana ヶ vakatakana ヷ vikatakana ヸ vekatakana ヹ vokatakana ヺ dotkatakana \u{30FB} prolongedkana ー iterationkatakana ヽ voicediterationkatakana ヾ";
const MORE_NAMES: [&str; 14] = [CYRILLIC_AFII, HEBREW_AFII, ARABIC_AFII, GREEK_AND_LATIN1, LATIN_EXTENDED, VIETNAMESE, CYRILLIC_LETTER_NAMES, PUNCTUATION_AND_MONEY, ARROWS_AND_MATH, BOXES_AND_SIGNS, HEBREW_NAMES, ARABIC_NAMES, THAI_NAMES, KANA_NAMES];
const EXTRA_MAC: &str = "Lslash lslash Scaron scaron Zcaron zcaron brokenbar Eth eth Yacute yacute Thorn thorn minus multiply onesuperior twosuperior threesuperior onehalf onequarter threequarters franc Gbreve gbreve Idotaccent Scedilla scedilla Cacute cacute Ccaron ccaron dcroat";

const WINDOWS_ORDER: &str = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»…ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡∙‚„‰ÂÊÁËÈÍÎÏÌÓÔÒÚÛÙıˆ˜ˉ˘˙˚¸˝˛ˇŁłŠšŽž¦ÐðÝýÞþ−×¹²³½¼¾₣ĞğİŞşĆćČčđ¯·ĂăĄąĎďĐĘęĚěĹĺĽľĿŀŃńŇňŐőŔŕŘřŚśŢţŤťŮůŰűŹźŻżΓΘΦαδεστφ‗‼ⁿ₧←↑→↓↔↕↨∟∩≡⌂⌐⌠⌡─│┌┐└┘├┤┬┴┼═║╒╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡╢╣╤╥╦╧╨╩╪╫╬▀▄█▌▐░▒▓■▬▲►▼◄○◘◙☺☻☼♀♂♠♣♥♦♪♫Ĳĳŉ′″℅ℓ□▪▫●◦ĀāĈĉĊċĒēĔĕĖėĜĝĠġĢģĤĥĦħĨĩĪīĬĭĮįĴĵĶķĸĻļŅņŊŋŌōŎŏŖŗŜŝŦŧŨũŪūŬŭŲųŴŵŶŷſǺǻǼǽǾǿ·ẀẁẂẃẄẅỲỳ‛‾₤℮⅛⅜⅝⅞ﬁﬂ΄΅ΆΈΉΊΌΎΏΐΑΒΔΕΖΗΙΚΛΜΝΞΟΠΡΣΤΥΧΨΩΪΫάέήίΰβγζηθικλμνξορςυχψωϊϋόύώЁЂЃЄЅІЇЈЉЊЋЌЎЏАБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюяёђѓєѕіїјљњћќўџҐґ―№";

pub fn windows_order(font: &str) -> &'static str {
    let family = font.split([',', '-']).next().unwrap_or_default().replace(' ', "");
    match family.trim_end_matches("mt").trim_end_matches("ps") {
        "arial" | "timesnewroman" | "couriernew" => WINDOWS_ORDER,
        "georgia" | "tahoma" | "verdana" => WINDOWS_ORDER.split_once('Ă').map_or("", |(shared, _)| shared),
        _ => "",
    }
}

const DINGBAT_ORDER: &str = " ✁✂✄☎✆✝✞✟✠✡☛☞✌✍✎✏✑✒✓✔✕✖✗✘✙✚✛✜✢✣✤✥✦✧★✩✪✫✬✭✮✯✰✱✲✳✴✵✶✷✸✹✺✻✼✽✾✿❀❁❂❃❄❅❆❇❈❉❊❋●❍■❏❑▲▼◆❖ ◗❘❙❚❯❱❲❳❨❩❬❭❪❫❴❵❛❜❝❞❡❢❣❤✐❥❦❧♠♥♦♣    ✉✈✇①②③④⑤⑥⑦⑧⑨⑩❶❷❸❹❺❻❼❽❾❿➀➁➂➃➄➅➆➇➈➉➊➋➌➍➎➏➐➑➒➓➔→➣↔↕➙➛➜➝➞➟➠➡➢➤➥➦➧➨➩➫➭➯➲➳➵➸➺➻➼➽➾➚➪➶➹➘➴➷➬➮➱✃❐❒❮❰";

pub fn dingbat(name: &str) -> Option<char> {
    let number = name.strip_prefix('a')?.parse().ok()?;
    DINGBAT_ORDER.chars().nth(number).filter(|&sign| sign != ' ')
}

pub struct GlyphNames {
    pub standard: &'static [&'static str],
    pub scalars: HashMap<&'static str, char>,
    names: HashMap<char, &'static str>,
    pub standard_codes: [Option<&'static str>; 256],
    pub mac_order: Vec<&'static str>,
}

pub static GLYPHS: LazyLock<GlyphNames> = LazyLock::new(GlyphNames::new);

impl GlyphNames {
    fn new() -> Self {
        let standard = &path_raster::STANDARD_NAMES[1..=228];
        let text = " !\"#$%&’()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_‘abcdefghijklmnopqrstuvwxyz{|}~¡¢£⁄¥ƒ§¤'“«‹›ﬁﬂ–†‡·¶•‚„”»…‰¿`´ˆ˜¯˘˙¨˚¸˝˛ˇ—ÆªŁØŒºæıłøœß¹¬µ™Ð½±Þ¼÷¦°þ¾²®−ð×³©ÁÂÄÀÅÃÇÉÊËÈÍÎÏÌÑÓÔÖÒÕŠÚÛÜÙÝŸŽáâäàåãçéêëèíîïìñóôöòõšúûüùýÿž";
        let mut map: HashMap<_, _> = standard.iter().copied().zip(text.chars()).collect();
        let mut pairs = OTHERS.split(' ');
        while let (Some(name), Some(value)) = (pairs.next(), pairs.next()) {
            if let Some(ch) = value.chars().next() {
                map.insert(name, ch);
            }
        }
        let mut scalars = map;
        let mut map = HashMap::new();
        for (&name, &ch) in scalars.iter() {
            let slot = map.entry(ch).or_insert(name);
            *slot = name.min(*slot);
        }
        let names = map;
        for group in MORE_NAMES {
            let mut pairs = group.split(' ');
            while let (Some(name), Some(value)) = (pairs.next(), pairs.next()) {
                if let Some(ch) = value.chars().next() {
                    scalars.entry(name).or_insert(ch);
                }
            }
        }
        let mut codes = [None; 256];
        let ranges = [
            32..=126,
            161..=175,
            177..=180,
            182..=189,
            191..=191,
            193..=200,
            202..=203,
            205..=208,
            225..=225,
            227..=227,
            232..=235,
            241..=241,
            245..=245,
            248..=251,
        ];
        for (index, &name) in ranges.into_iter().flatten().zip(standard.iter()) {
            codes[index] = Some(name)
        }

        let mac_order = [".notdef", ".null", "nonmarkingreturn"]
            .into_iter()
            .chain(MAC[32..].iter().flatten().map(|ch| names.get(ch).copied().unwrap_or_default()))
            .chain(EXTRA_MAC.split_ascii_whitespace())
            .collect();
        Self { standard, scalars, names, standard_codes: codes, mac_order }
    }

    pub fn placed(&self, glyph: usize) -> Option<char> {
        self.scalar(self.mac_order.get(glyph)?)
    }
    pub fn name(&self, ch: char) -> Option<&'static str> {
        self.names.get(&ch).copied()
    }

    /// The text of a glyph name by the Adobe Glyph List rules: the part after the first dot is dropped and the
    /// rest is split at underscores, each piece being a listed name, `uniXXXX...` (any number of four-digit
    /// groups) or `uXXXX` to `uXXXXXX`. Pieces that name nothing are left out.
    pub fn text(&self, name: &str) -> Option<String> {
        let base = name.split_once('.').filter(|(head, _)| !head.is_empty()).map_or(name, |(head, _)| head);
        let text: String = base.split('_').filter_map(|part| self.piece(part)).collect();
        (!text.is_empty()).then_some(text)
    }

    fn piece(&self, part: &str) -> Option<String> {
        if let Some(&ch) = self.scalars.get(part) {
            return Some(ch.to_string());
        }
        if let Some(hex) = part.strip_prefix("uni")
            && hex.len() > 4
            && hex.len() % 4 == 0
            && hex.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return Some(
                hex.as_bytes()
                    .chunks(4)
                    .filter_map(|group| char::from_u32(u32::from_str_radix(std::str::from_utf8(group).ok()?, 16).ok()?))
                    .collect(),
            );
        }
        self.scalar(part).map(String::from)
    }

    pub fn scalar(&self, name: &str) -> Option<char> {
        let base = name.split_once('.').filter(|(head, _)| !head.is_empty()).map_or(name, |(head, _)| head);
        if let Some(&ch) = self.scalars.get(base) {
            return Some(ch);
        }
        let (hex, count) =
            if let Some(hex) = base.strip_prefix("uni") { (hex, 4) } else { (base.strip_prefix('u')?, 6) };
        let digits = hex.get(..hex.len().min(count))?;
        if digits.len() < 4 || !digits.is_ascii() {
            return None;
        }
        char::from_u32(u32::from_str_radix(digits, 16).ok()?)
    }
}
type Encoding = [Option<char>; 256];

fn codes(groups: &[(usize, &str)]) -> Encoding {
    let mut codes = [None; 256];
    for &(start, text) in groups {
        for (slot, ch) in codes[start..].iter_mut().zip(text.chars()) {
            *slot = Some(ch)
        }
    }
    codes
}

fn latin(start: usize, end: usize, codes: &mut Encoding) {
    for (i, slot) in codes.iter_mut().enumerate().take(end + 1).skip(start) {
        *slot = char::from_u32(i as u32)
    }
}

pub static WINDOWS: LazyLock<Encoding> = LazyLock::new(|| {
    let mut table = codes(&[(128, "€•‚ƒ„…†‡ˆ‰Š‹Œ•Ž••‘’“”•–—˜™š›œ•žŸ")]);
    latin(32, 126, &mut table);
    latin(160, 255, &mut table);
    table[0xad] = Some('-');
    table
});

pub static MAC: LazyLock<Encoding> = LazyLock::new(|| {
    let mut table = codes(&[(
        128,
        "ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»…\u{A0}ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄¤‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\u{F8FF}ÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ",
    )]);
    latin(32, 126, &mut table);
    table
});

pub static SYMBOL: LazyLock<Encoding> = LazyLock::new(|| {
    codes(&[
        (32, " !∀#∃%&∋()∗+,−./0123456789:;<=>?≅ΑΒΧ∆ΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ[∴]⊥_‾αβχδεφγηιϕκλµνοπθρστυϖωξψζ{|}∼"),
        (160, "€ϒ′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…⏐⎯↵ℵℑℜ℘⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓◊〈®©™∑⎛⎜⎝⎡⎢⎣⎧⎨⎩⎪ 〉∫⌠⎮⌡⎞⎟⎠⎤⎥⎦⎫⎬⎭"),
    ])
});

pub static DINGBATS: LazyLock<Encoding> = LazyLock::new(|| {
    let mut codes = [None; 256];
    codes[32] = Some(' ');
    for (start, end, base) in [
        (33, 126, 0x2701),
        (0xa1, 0xa7, 0x2761),
        (0xac, 0xb5, 0x2460),
        (0xb6, 0xd4, 0x2776),
        (0xd8, 0xef, 0x2798),
        (0xf1, 0xfe, 0x27b1),
    ] {
        for (i, slot) in codes[start..=end].iter_mut().enumerate() {
            *slot = char::from_u32(base + i as u32)
        }
    }
    for (code, ch) in [
        (0x25, 0x260e),
        (0x2a, 0x261b),
        (0x2b, 0x261e),
        (0x48, 0x2605),
        (0x6c, 0x25cf),
        (0x6e, 0x25a0),
        (0x73, 0x25b2),
        (0x74, 0x25bc),
        (0x75, 0x25c6),
        (0x77, 0x25d7),
        (0xa8, 0x2663),
        (0xa9, 0x2666),
        (0xaa, 0x2665),
        (0xab, 0x2660),
        (0xd5, 0x2192),
        (0xd6, 0x2194),
        (0xd7, 0x2195),
    ] {
        codes[code] = char::from_u32(ch)
    }
    codes
});
