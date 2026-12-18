'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
module.exports=({assert,at,write,json,hash,child,check,root})=>{
  const prefs='AppData/Roaming/clawd-on-desk/clawd-prefs.json';
  fs.mkdirSync(path.dirname(at(prefs)),{recursive:true});
  const original={customApplications:[{id:'keep'}],agents:{keep:{enabled:true}},other:'intact'};
  const launcher=at('ChatGPT Desktop Bridge.cmd');
  const id='custom-chatgpt-desktop-bridge-'+crypto.createHash('sha256').update(launcher.toLowerCase()).digest('hex').slice(0,12);
  const exe=at('mock app/Clawd on Desk.exe');
  fs.mkdirSync(path.dirname(exe));
  fs.writeFileSync(exe,'fixture');
  const cfg={clawdPath:exe,catalogDb:at('missing.db')};
  const configure=(arg,fail=false)=>child(process.execPath,['scripts/configure.cjs',arg],fail);
  function invoke(script,agentId=id,bom=false,fail=false) {
    fs.writeFileSync(at('config.json'),(bom?'\uFEFF':'')+JSON.stringify({...cfg,agentId}));
    // Only the copied .cjs file runs. The wrapper never sees a real profile.
    return child(process.execPath,['-e',
      'const os=require("node:os");if(process.env.APPDATA!==require("node:path").join(process.cwd(),"AppData","Roaming")||os.homedir()!==process.cwd()||process.env.BRIDGE_FIXTURE!==process.cwd())throw Error("Profile not isolated");require("./scripts/'+script+'-agent.cjs");'],fail);
  }
  const test=(name,fn,known)=>check('registration',name,()=>{write(prefs,original);fn();},known);
  test('reject ID mismatch before writing',()=>{
    const p=invoke('register','incorrect',false,true);
    assert.ok(p.stderr.includes(id));assert.deepEqual(json(prefs),original);
  });
  test('path-derived ID, backup and preferences retained',()=>{
    invoke('register');
    const data=json(prefs);
    assert.equal(data.other,'intact');assert.deepEqual(data.agents.keep,original.agents.keep);
    assert.deepEqual(json('backup/clawd-prefs.latest-backup.json'),original);
    assert.equal(data.customApplications[1].id,id);
    assert.equal(data.customApplications[1].sourcePath,root);
    assert.equal(data.customApplications[1].executablePath,launcher);
    assert.equal(data.agents[id].enabled,true);assert.equal(data.agents[id].permissionsEnabled,false);
  });
  test('idempotent registration preserves disabled gate',()=>{
    invoke('register');
    const data=json(prefs);data.agents[id].enabled=false;write(prefs,data);
    invoke('register');assert.equal(json(prefs).customApplications.length,2);assert.equal(json(prefs).agents[id].enabled,false);
  });
  test('registration and removal round trip',()=>{
    invoke('register');invoke('unregister');assert.deepEqual(json(prefs),original);
  });
  const slots = n => Array.from({length:n}, (_,i)=>({
    id:'custom-sample-'+i.toString(16).padStart(12,'0'),name:'Sample '+i,
    processName:'sample.exe',sourcePath:root,executablePath:at('sample '+i+'.exe')
  }));
  const own = {...slots(1)[0],id,executablePath:launcher};
  function seed(apps) {
    write(prefs,{...original,customApplications:apps});
  }
  function backupHashes() {
    if (!fs.existsSync(at('backup'))) return [];
    return fs.readdirSync(at('backup')).sort().map(file=>[file,hash(at('backup/'+file))]);
  }
  function refuse(pattern) {
    const before=hash(at(prefs)), backups=backupHashes();
    const result=invoke('register',id,true,true);
    assert.match(result.stderr,pattern);
    assert.equal(hash(at(prefs)),before);
    assert.deepEqual(backupHashes(),backups);
  }
  test('31 applications allow Bridge in the last slot',()=>{
    const apps=slots(31);seed(apps);invoke('register');
    const saved=json(prefs).customApplications;
    assert.equal(saved.length,32);assert.deepEqual(saved.slice(0,31),apps);assert.equal(saved[31].id,id);
  });
  test('32 applications refuse registration without preference or backup writes',()=>{
    seed(slots(32));refuse(/32\/32.*Free a slot/);
  });
  test('over-capacity file is not truncated',()=>{
    seed(slots(35));refuse(/32\/32/);
  });
  test('re-registration at slot 32 preserves disabled settings',()=>{
    seed([...slots(31),own]);
    const data=json(prefs);data.agents[id]={enabled:false,custom:123};write(prefs,data);
    invoke('register');
    const saved=json(prefs);
    assert.equal(saved.customApplications.length,32);
    assert.equal(saved.customApplications[31].id,id);
    assert.equal(saved.agents[id].enabled,false);assert.equal(saved.agents[id].custom,123);
  });
  test('existing but hidden Bridge beyond slot 32 cannot report success',()=>{
    seed([...slots(32),own]);refuse(/32\/32/);
  });
  test('removal still works at and beyond capacity',()=>{
    for(const n of [31,32]) {
      const apps=slots(n);seed([...apps,own]);invoke('unregister');
      assert.deepEqual(json(prefs),{...original,customApplications:apps});
    }
  });
  test('duplicate, incomplete and malformed rows consume no extra slots and stay intact',()=>{
    const apps=slots(31), last=slots(32)[31];
    apps.unshift(null,{},'bad',{...apps[0],id:' '+apps[0].id+'\0 '},
      {...last,id:'invalid'},...['name','sourcePath','processName','executablePath'].map(k=>({...last,[k]:' \0 '})));
    seed(apps);invoke('register');
    const saved=json(prefs).customApplications;
    assert.deepEqual(saved.slice(0,-1),apps);assert.equal(saved.at(-1).id,id);
  });
  test('normalized valid rows occupy slots even when disabled',()=>{
    const apps=slots(32);apps[0].id=' '+apps[0].id+'\0 ';
    write(prefs,{customApplications:apps,agents:{[apps[1].id]:{enabled:false}}});
    refuse(/32\/32/);
  });
  test('repairing an incomplete Bridge must not displace another app',()=>{
    seed([{...own,name:''},...slots(32)]);refuse(/32\/32/);
  });
  test('ambiguous normalized Bridge ID fails before writing',()=>{
    seed([{...own,id:' '+id},own]);refuse(/ownership/);
  });
  test('visible Bridge can be updated without trimming an oversized list',()=>{
    const others=slots(34);seed([own,...others]);invoke('register');
    assert.deepEqual(json(prefs).customApplications.slice(1),others);
  });
  for(const action of ['register','unregister']){
    test(action+' accepts BOM in configuration and preferences',()=>{
      if(action==='unregister')invoke('register');
      fs.writeFileSync(at(prefs),'\uFEFF'+JSON.stringify(json(prefs)));
      invoke(action,id,true);
      assert.equal(!!json(prefs).agents[id],action==='register');
    });
    test(action+' rejects foreign executable for same ID',()=>{
      write(prefs,{customApplications:[{id,executablePath:'different.cmd'}]});
      const before=hash(at(prefs));
      assert.match(invoke(action,id,false,true).stderr,/ownership/);
      assert.equal(hash(at(prefs)),before);
    });
  }
  test('unregister refuses unrelated configured ID',()=>{
    invoke('unregister','keep',false,true);assert.deepEqual(json(prefs),original);
  });
  test('unregister already absent leaves preferences untouched',()=>{
    const before=hash(at(prefs));invoke('unregister');assert.equal(hash(at(prefs)),before);
  });
  test('malformed preferences fail closed',()=>{
    write(prefs,{agents:[]});invoke('register',id,false,true);assert.deepEqual(json(prefs),{agents:[]});
  });
  test('create config for this directory, optional catalog warning',()=>{
    fs.unlinkSync(at('config.json'));
    assert.match(configure(exe).stderr,/Catalog unavailable/);
    const data=json('config.json');
    assert.equal(data.agentId,id);assert.equal(data.clawdPath,exe);
    assert.equal(data.catalogDb,at('.codex/sqlite/codex.db'));
    assert.deepEqual(data.recognition,json('config.example.json').recognition);
    configure('--check');
  });
  test('check UTF-8 BOM config and refuse replacement',()=>{
    fs.writeFileSync(at('config.json'),'\uFEFF'+JSON.stringify({...cfg,agentId:id,custom:'unchanged'}));
    const before=hash(at('config.json'));
    configure('--check');configure(exe,true);assert.equal(hash(at('config.json')),before);
  });
  test('invalid polling interval and missing executable rejected',()=>{
    for(const value of [{pollMilliseconds:-1},{clawdPath:at('missing.exe')}]) {
      write('config.json',{...cfg,agentId:id,...value});configure('--check',true);
    }
  });
  test('invalid JSON does not echo private contents',()=>{
    fs.writeFileSync(at('config.json'),'{private-sample');
    assert.doesNotMatch(configure('--check',true).stderr,/private-sample/);
  });
};
