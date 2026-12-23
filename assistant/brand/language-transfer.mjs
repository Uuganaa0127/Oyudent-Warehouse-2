import {randomUUID,createHash} from 'node:crypto';
import {validate as validateTerms} from './terms.mjs';

const type='Oyudent Language',version=1;
const columns=['title','brand','ref','source','dimensions','packaging','en','mn','mnName'];
const normalize=s=>String(s??'').normalize('NFKC').trim().replace(/\s+/gu,' ').toLowerCase();
const facts=r=>JSON.stringify(columns.slice(0,6).map(k=>normalize(r[k])));
const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const validDate=s=>typeof s==='string'&&s.length===24&&Number.isFinite(Date.parse(s))&&new Date(s).toISOString()===s;
function check(ok){
  if(!ok)throw Error('Choose an intact Oyudent language, Learning.json or Approved.json file.');
}
function memory(r,fields){
  check(r&&validDate(r.approved)&&typeof r.id==='string'&&/^[\w-]{1,100}$/.test(r.id));
  const picked={};
  for(const k of columns){
    check(r[k]===undefined||typeof r[k]==='string');
    picked[k]=r[k]??'';
  }
  const value=fields(picked);
  check(value.source&&value.mnName&&/[а-яА-ЯёЁөӨүҮ]/u.test(value.mn)&&/[a-z]/i.test(value.en));
  const record={id:r.id,approved:r.approved};
  for(const k of columns)record[k]=value[k]||'';
  return record;
}
function corrections(entries,records){
  const ids=new Map(records.map(r=>[r.id,r.title]));
  const rows=[];
  for(const c of entries){
    if(c?.approved!==true||!ids.has(c.id))continue;
    check(validDate(c.date)&&Array.isArray(c.changes)&&c.changes.length<=20);
    const changes=[];
    for(const change of c.changes){
      if(!['mn','en','mnName'].includes(change?.field))continue;
      const {field,before,after}=change;
      check([before,after].every(v=>typeof v==='string'&&v.length<=5000));
      if(before!==after)changes.push({field,before,after});
    }
    const revision=Number.isSafeInteger(c.revision)&&c.revision>0?c.revision:1;
    if(changes.length)rows.push({id:c.id,title:ids.get(c.id),revision,date:c.date,approved:true,changes});
  }
  return rows;
}
function counts(data){
  return {memories:data.records.length,corrections:data.corrections.length,terms:data.terms.length};
}
function sanitize(file,fields){
  if(Array.isArray(file))file={type,version,records:file,terms:[],corrections:[]};
  check(file&&[type,'Oyudent Learning'].includes(file.type)&&file.version===1);
  check([file.records,file.corrections,file.terms].every(Array.isArray));
  check(Buffer.byteLength(JSON.stringify(file))<=15999000);
  const records=file.records.filter(r=>!r?.example).map(r=>memory(r,fields));
  return {type,version,records,corrections:corrections(file.corrections,records),terms:validateTerms(file.terms)};
}

export function createLanguageTransfer({db,terms,fields}){
  let pending;
  const existing=()=>{
    const data=db.get();
    const records=[...data.records,...(data.languageRecords||[])];
    const history=[...(data.corrections||[]),...(data.languageCorrections||[])];
    return {records,history,terms:terms.list()};
  };
  return async function language(action,x={}){
    const current=existing();
    if(action==='languageExport'){
      const records=current.records.filter(r=>r.approved&&!r.example).map(r=>memory(r,fields));
      const file={type,version,records,corrections:corrections(current.history,records),terms:current.terms};
      if(Buffer.byteLength(JSON.stringify(file))>15999000)throw Error('Export exceeds 16 MB. Use Learning → Transfer for a full local backup.');
      return {file,...counts(file)};
    }
    if(action==='languagePreview'){
      pending=null;
      const incoming=sanitize(x.file,fields);
      const ids=new Set(current.records.map(r=>r.id));
      const seen=new Set(current.records.map(facts));
      const records=incoming.records.filter(r=>{
        const key=facts(r);
        if(ids.has(r.id)||seen.has(key))return false;
        ids.add(r.id);seen.add(key);return true;
      });
      const known=new Set(current.terms.map(t=>normalize(t.en)));
      const added=incoming.terms.filter(t=>!known.has(normalize(t.en))).slice(0,2000-current.terms.length);
      const history=corrections(incoming.corrections,records);
      const changes=[...new Map(history.map(c=>[digest(c),c])).values()];
      const payload={records,corrections:changes,terms:added};
      const skipped=incoming.records.length-records.length+incoming.terms.length-added.length;
      const token=randomUUID();
      pending={token,payload,signature:digest(current),expires:Date.now()+900000};
      return {...counts(payload),skipped,token,examples:records.slice(0,3).map(({title,en,mn})=>({title,en,mn}))};
    }
    if(action==='languageImport'){
      if(x.confirmed!==true||!pending||x.token!==pending.token||Date.now()>pending.expires||digest(current)!==pending.signature)
        throw Error('Review the current file again before importing.');
      const payload=pending.payload;
      pending=null;
      const merged=terms.merge(payload.terms);
      try{
        if(payload.records.length)db.update(data=>{
          (data.languageRecords??=[]).push(...payload.records);
          (data.languageCorrections??=[]).push(...payload.corrections);
        });
      }catch(error){
        if(merged.added)terms.applySync(current.terms);
        throw error;
      }
      return {...counts(payload),terms:merged.added};
    }
    throw Error('Unknown language transfer action.');
  };
}
