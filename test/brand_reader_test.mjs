import {test} from 'node:test';
import assert from 'node:assert/strict';
import {find,inspect} from '../assistant/brand/reader.mjs';
import {publicURL,publicAddress,parseDDG} from '../assistant/brand/web.mjs';
import {language} from '../assistant/brand/translations.mjs';

test('Brand search results are public links and clearly mark offline fallback', async()=>{
  const search=async q=>{
    assert.equal(q,'Demo X22');
    return parseDDG('<a class="result__a" href="https://example.org/product/demo">Demo X22</a><a class="result__a" href="https://localhost/">Unsafe</a>');
  };
  const matches=await find({brand:'Demo',query:'X22'},{search});
  assert.equal(matches.items.length,1);
  assert.equal(matches.items[0].title,'Demo X22');
  const backup=await find({brand:'VITA'},{read:async()=>{throw Error('offline')}});
  assert.match(backup.items[0].snippet,/Saved manufacturer/);
});

test('Catalogue pages disclose no query to search and filter by product',async()=>{
  const read=async url=>({url,text:'<a href="/products/tray">Glass tray</a><a href="/products/mirror">Mirror</a>'});
  const {items}=await find({brand:'Demo',catalogUrl:'https://example.org/products',query:'tray'},
    {read,search:async()=>assert.fail('Unexpected search')});
  assert.deepEqual(items.map(i=>i.title),['Glass tray']);
});

test('Structured product, measurements and pictures are retained without a price',async()=>{
  const url='https://example.org/products/tray';
  const html='<script type="application/ld+json">'+JSON.stringify({
    '@type':'Product',name:'Glass tray',brand:{name:'Demo'},sku:'A-42',
    description:'For mixing dental porcelain. 20 mm, 4 g.',
    image:['https://example.org/tray.png','https://example.org/broken.jpg'],
    offers:{price:900,priceCurrency:'MNT'},
  })+'</script>';
  const bytes=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRvkAAAAASUVORK5CYII=','base64');
  const product=await inspect({url},{read:async()=>({url,text:html}),raster:async link=>{
    if(link.endsWith('broken.jpg'))throw Error('missing');
    return {type:'image/png',bytes};
  }});
  assert.equal(product.brand,'Demo');
  assert.equal(product.ref,'A-42');
  assert.equal(product.title,'Glass tray');
  assert.equal(product.weight,'4 g');
  assert.equal(product.size,'20 mm');
  assert.equal(product.price,undefined);
  assert.deepEqual(product.photos,[bytes.toString('base64')]);
});

test('Prefer manufacturer part numbers over retailer codes and leave ambiguous variants unselected',async()=>{
  const url='https://example.org/products/mirror';
  async function ref(mpn) {
    const data={'@type':'Product',name:'Mirror',mpn,sku:'SHOP-018'};
    const text='<script type="application/ld+json">'+JSON.stringify(data)+'</script>';
    return (await inspect({url},{read:async()=>({url,text})})).ref;
  }
  assert.equal(await ref('D-42'),'D-42');
  assert.equal(await ref(['D-42','D-43']),'');
});

test('Reject private networks, credentials, nonstandard ports and checkout URLs',()=>{
  for(const url of ['http://example.org','file:///C:/local','https://127.0.0.1','https://example.local','https://a:b@example.org','https://example.org:8080','https://example.org/cart','https://example.org/?add-to-cart=23']) {
    assert.throws(()=>publicURL(url));
  }
  for(const ip of ['127.0.0.1','192.168.1.1','10.0.0.1','169.254.169.254','::1'])assert.equal(publicAddress(ip),false);
});

test('Original product search supports Chinese dental terms and keeps search terms separate from product facts',async()=>{
  const {items}=await find({brand:'Example',query:'dental mirror',language:'zh'},{
    search:async phrase=>{
      assert.match(phrase,/口镜/);
      return [{title:'Example 口镜',url:'https://example.org/mirror'}];
    },
  });
  assert.equal(items[0].title,'Example 口镜');
  assert.equal(items[0].source,undefined);
});

test('Translation examples, term hints and language transfer use only reviewed text',async()=>{
  const item={title:'Glass tray',brand:'Example',source:'A glass tray for mixing porcelain.'};
  const records=[{...item,id:'test',approved:new Date().toISOString(),url:'https://example.org/private',
    photos:['PRIVATE'],stock:50,en:'Mixing tray.',mn:'Шилэн хавтан.',mnName:'Шилэн хавтан'}];
  const terms=[{en:'glass tray',mn:'шилэн хавтан'}];
  const {file}=await language({action:'languageExport',records,terms});
  assert.doesNotMatch(JSON.stringify(file),/private|stock/i);
  const recovered=await language({action:'languagePreview',file});
  assert.equal(recovered.records[0].mnName,records[0].mnName);
  assert.deepEqual(recovered.terms,terms);
  const prompt=await language({action:'prompt',records,terms,item:{...item,title:'Glass tray 42'}});
  assert.equal(prompt.examples,1);
  assert.match(prompt.messages[0].content,/шилэн хавтан/);
  assert.doesNotMatch(JSON.stringify(prompt),/private|stock/i);
  assert.equal((await language({action:'prompt',records,item})).exact.en,'Mixing tray.');
  assert.equal((await language({action:'languagePreview',file,records,terms})).skipped,2);
  await assert.rejects(language({action:'languagePreview',file:{...file,records:[{...records[0],approved:null}]}}));
});

test('Product research accepts a REF alone or a supplier catalogue without selecting a brand',async()=>{
  const result=await find({query:'MM99'},{search:async q=>{
    assert.equal(q,'MM99');
    return [{url:'https://example.org/products/MM99',title:'Probe MM99'}];
  }});
  assert.equal(result.items[0].title,'Probe MM99');
  const page=await find({catalogUrl:'https://example.org/products'},{
    read:async url=>({url,text:'<a href="/products/tray">Dental tray</a>'}),
    search:async()=>assert.fail('Unexpected network lookup'),
  });
  assert.equal(page.items[0].title,'Dental tray');
  await assert.rejects(find({query:' '}));
});
