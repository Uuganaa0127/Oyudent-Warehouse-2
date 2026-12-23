import {publicURL, readWeb, readRaster, searchWeb} from './web.mjs';
import {discoverBrand, knownProducts} from './discover.mjs';
import {extractProduct} from './extract.mjs';
import {extension, photoCandidates} from './photos.mjs';
import {detectPack} from './pack.mjs';

import {productSearch} from './search.mjs';

const terms=s=>s.trim().toLowerCase().split(/\s+/).filter(Boolean);

// Link lists only. Saved links are explicitly marked and never used as product facts.
export async function find({brand='', query='', catalogUrl='',language='auto'}, {read=readWeb, search=searchWeb}={}) {
  if (typeof brand!=='string'||typeof query!=='string'||typeof catalogUrl!=='string'||
      brand.length>100 || query.length>200 || /:\/\//.test(brand+query) || !(brand.trim()||query.trim()||catalogUrl.trim())) {
    throw Error('Enter a product name, reference, brand or catalogue URL.');
  }
  const known=knownProducts(brand);
  const items=new Map();
  let nextUrl='',warning='';
  function add(rows,snippet,filter=false) {
    for (const row of rows) {
      const url=publicURL(row.url).href;
      if (items.has(url)) continue;
      if (filter && !terms(query).every(w=>(row.title+' '+url).toLowerCase().includes(w))) continue;
      items.set(url,{title:row.title,url,snippet});
    }
  }
  try {
    if (catalogUrl || !query) {
      const page=await discoverBrand({brand,catalogURL:catalogUrl},{read,search});
      nextUrl=page.nextURL||'';warning=page.warning||'';
      add(page.items,page.warning?.includes('saved manufacturer')?'Saved manufacturer link · verify online':'Catalogue · verify brand and variant',true);
    } else if (language==='zh'||language==='en') {
      const page=await productSearch({brand,query,language},{search});
      warning=page.warning;
      add(page.items,'Product search · verify brand and variant');
    } else {
      const rows=await search([brand,query].filter(Boolean).join(' '));
      add(rows,'Web result · verify brand and variant');
    }
  } catch (error) {
    if (catalogUrl) throw error;
    add(known,'Saved manufacturer link · verify online',true);
    if (!items.size) throw Error('Web search is unavailable. Paste a public manufacturer link or enter product details manually.');
  }
  if (!catalogUrl) add(known,'Saved manufacturer link · verify online',true);
  return {items:[...items.values()],nextUrl,warning};
}

export async function inspect({url,brand=''}, {read=readWeb, raster=readRaster}={}) {
  const page=await read(publicURL(url).href);
  const p=extractProduct(page.text,page.url);
  if (!p.title && !p.description) throw Error('No readable product details. Enter verified details manually.');
  const source=[p.description,p.packFacts].filter(Boolean).join('\n').slice(0,5000);
  const pack=detectPack(p.title+'\n'+source);
  // Do not silently pick the first of multiple possible measurements.
  const weights=pack.packaging.split(' · ').filter(s=>/\d\s*(?:mg|gr?|kg|µg|г|кг|мг)$/iu.test(s));
  const size=pack.dimensions.includes(' · ')?'':pack.dimensions;
  const candidates=photoCandidates(page.text,page.url).slice(0,4);
  const photos=await Promise.all(candidates.map(async link=>{
    try {
      const {bytes,type}=await raster(publicURL(link).href);
      extension(type,bytes);
      return bytes.toString('base64');
    } catch { return null; }
  }));
  return {title:p.title,brand:p.brand||brand,ref:p.sku,url:page.url,source,
    size,weight:weights.length===1?weights[0]:'',
    photos:[...new Set(photos.filter(Boolean))].slice(0,4)};
}
