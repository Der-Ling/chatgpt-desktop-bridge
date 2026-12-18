'use strict';
const fs=require('node:fs');
const {DatabaseSync}=require('node:sqlite');
module.exports = ({assert,at,hash,json,child,check}) => {
  const dbPath=at('fixture.db');
  const db=new DatabaseSync(dbPath);
  try {
    db.exec('CREATE TABLE local_thread_catalog(thread_id TEXT PRIMARY KEY,display_title TEXT,source_created_at INTEGER,source_updated_at INTEGER,chatgpt_async_status TEXT,source_kind TEXT)');
    const stmt=db.prepare('INSERT INTO local_thread_catalog VALUES (?,?,?,?,?,?)');
    const add=(id,title,t,kind='chatgpt')=>stmt.run(id,title,t,t,'synthetic',kind);
    add('old','Older',1);
    for (let i=0;i<305;i++) add('r'+i,'Row '+i,10+i);
    for (let i=0;i<7;i++) add('d'+i,'D UP',500+i);
    add('local','Local',900,'codex');
    add('both','Shared',901,'codex');
    add('g','Shared',902);
    add('a','Alpha',903);
    add('b','Beta',904);
    add('c','Gamma',905);
    add('z','中文测试',906);
  } finally { db.close(); }
  const before=hash(dbPath);
  function query(opts,bom=false) {
    fs.writeFileSync(at('input.json'),(bom?'\uFEFF':'')+JSON.stringify({dbPath,...opts}));
    child(process.execPath,['--no-warnings','scripts/catalog-query.cjs','input.json','output.json']);
    return json('output.json');
  }
  const test=(name,fn)=>check('catalog',name,fn);
  test('BOM and UTF-8 title',()=>assert.equal(query({title:'中文测试'},true).byTitle[0].id,'z'));
  test('case/space folding, newest five',()=>assert.deepEqual(query({title:' d   UP '}).byTitle.map(r=>r.id),['d6','d5','d4','d3','d2']));
  test('split sources with equal titles',()=>{const q=query({title:'Shared'});assert.equal(q.byTitle[0].id,'g');assert.equal(q.localByTitle[0].id,'both');});
  test('lookup horizon excludes old title but ID works',()=>{
    const q=query({title:'Older',ids:['old','missing','local',null]});
    assert.equal(q.byTitle.length,0);assert.deepEqual(Object.keys(q.byIds),['old']);
  });
  test('recent limit capped at 50, only GPT',()=>{const q=query({recentLimit:999});assert.equal(q.recent.length,50);assert.ok(q.recent.every(r=>r.sourceKind==='chatgpt'));});
  test('absent database returns failure without creating it',()=>{
    fs.writeFileSync(at('missing.json'),JSON.stringify({dbPath:at('missing.db')}));
    const p=child(process.execPath,['--no-warnings','scripts/catalog-query.cjs','missing.json','never.json'],true);
    assert.match(p.stderr,/unable to open database/i);assert.ok(!fs.existsSync(at('missing.db')) && !fs.existsSync(at('never.json')));
  });
  test('database byte integrity',()=>assert.equal(hash(dbPath),before));
};
