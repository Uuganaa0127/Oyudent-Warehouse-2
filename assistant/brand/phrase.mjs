// Shared by the local server and the browser so the preview matches the submitted terms.
// These are search synonyms only. They never become claims in the saved product record.
const dentalTerms=[
  [/\b(?:dental )?(?:micro ?brush(?:es)?|micro ?applicators?|applicator brushes?)\b/gi,'涂药棒'],
  [/\b(?:sterili[sz]ation|autoclave|sterile) (?:pouch(?:es)?|bags?)\b/gi,'灭菌袋'],
  [/\b(?:sterili[sz]ation|autoclave) rolls?\b/gi,'灭菌卷袋'],
  [/\b(?:saliva ejectors?|saliva suction tubes?)\b/gi,'吸唾管'],
  [/\b(?:suction tubes?|suction tips?|aspirator tips?)\b/gi,'吸引管'],
  [/\b(?:air[ -]?water|three[ -]?way|3[ -]?way) syringe tips?\b/gi,'三用枪头'],
  [/\b(?:glass mixing (?:slabs?|plates?|trays?)|mixing glass)\b/gi,'玻璃调拌板'],
  [/\b(?:porcelain|ceramic) (?:mixing )?(?:trays?|palettes?)\b/gi,'调瓷板'],
  [/\b(?:mixing tips?|mixing nozzles?)\b/gi,'混合头'],
  [/\b(?:impression trays?|dental trays?)\b/gi,'印模托盘'],
  [/\bimpression materials?\b/gi,'印模材料'],
  [/\b(?:mouth|dental) mirrors?\b/gi,'口镜'],
  [/\b(?:cheek|lip|mouth) retractors?\b/gi,'开口器'],
  [/\b(?:dental )?bibs?\b/gi,'牙科围巾'],
  [/\b(?:barrier|protective) films?\b/gi,'保护膜'],
  [/\b(?:cotton rolls?|cotton wool rolls?)\b/gi,'棉卷'],
  [/\b(?:cotton pellets?|cotton balls?)\b/gi,'棉球'],
  [/\b(?:cotton swabs?|cotton buds?)\b/gi,'棉签'],
  [/\b(?:gauze pads?|gauze swabs?|gauze)\b/gi,'纱布'],
  [/\b(?:rubber|dental) dams?\b/gi,'橡皮障'],
  [/\b(?:gingival )?retraction cords?\b/gi,'排龈线'],
  [/\b(?:dental )?floss\b/gi,'牙线'],
  [/\binterdental brush(?:es)?\b/gi,'牙间刷'],
  [/\b(?:diamond burs?|diamond drills?)\b/gi,'金刚砂车针'],
  [/\b(?:tungsten )?carbide burs?\b/gi,'钨钢车针'],
  [/\b(?:dental )?burs?\b/gi,'车针'],
  [/\b(?:polishing|polisher) (?:discs?|disks?)\b/gi,'抛光片'],
  [/\bpolishing paste\b/gi,'抛光膏'],
  [/\b(?:root canal|endo(?:dontic)?) files?\b/gi,'根管锉'],
  [/\b(?:composite resin|resin composite|composites?)\b/gi,'复合树脂'],
  [/\b(?:zirconia|zro2) (?:discs?|disks?|blocks?|blanks?)\b/gi,'氧化锆瓷块'],
  [/\b(?:shade guides?|shade tabs?)\b/gi,'比色板'],
  [/\b(?:mouth rinsing cups?|rinsing cups?|paper cups?)\b/gi,'漱口杯'],
  [/\b(?:denture|retainer|aligner) (?:box(?:es)?|cases?)\b/gi,'假牙盒'],
  [/\borthodontic brackets?\b/gi,'正畸托槽'],
  [/\b(?:dental )?(?:wedges?|interdental wedges?)\b/gi,'牙间楔'],
  [/\b(?:dental )?handpieces?\b/gi,'牙科手机'],
  [/\b(?:dental )?curing lights?\b/gi,'光固化机'],
  [/\b(?:nitrile gloves?)\b/gi,'丁腈手套'],
  [/\b(?:stainless steel)\b/gi,'不锈钢'],
  [/\b(?:non[ -]?woven)\b/gi,'无纺布'],
  [/\b(?:disposable|single[ -]use)\b/gi,'一次性'],
  [/\bself[ -]seal(?:ing)?\b/gi,'自封'],
  [/\bplastic\b/gi,'塑料'],[/\bsilicone\b/gi,'硅胶'],[/\btransparent\b/gi,'透明'],
  [/\bblue\b/gi,'蓝色'],[/\bwhite\b/gi,'白色'],[/\bpink\b/gi,'粉色'],
  [/\bdental\b/gi,'牙科'],[/\b(?:orthodontic|ortho)\b/gi,'正畸'],
  [/(\d+)\s*(?:pieces?|pcs?)\b/gi,'$1个'],[/\b(?:box|boxes)\b/gi,'盒'],[/\b(?:bag|bags)\b/gi,'袋'],
  [/\b(?:packs?|packets?)\b/gi,'包']
];
const zhTerms=v=>dentalTerms.reduce((s,[re,word])=>s.replace(re,word),v);
const clean=v=>String(v??'').normalize('NFKC').replace(/\s+/g,' ').trim();
export function buildPhrase(input){
  const term=clean(input.query),brand=clean(input.brand),ref=clean(input.ref),size=clean(input.size),pack=clean(input.packaging);
  const chinese=input.language==='zh'||(input.language!=='en'&&/\p{Script=Han}/u.test(term+brand+pack));
  const product=chinese?zhTerms(term):term;
  const context=chinese?(/牙科|口腔|齿科/.test(product)?'':'牙科'):(/dental|orthodontic|dentistry/i.test(product)?'':'dental');
  const phrase=[brand,product,ref,size,chinese?zhTerms(pack):pack,context].filter(Boolean).join(' ');
  return {phrase,chinese};
}
