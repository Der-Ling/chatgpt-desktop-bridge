'use strict';
// Offline, dependency-free runner. One private tree for each invocation.
const fs = require('node:fs');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const repo = path.dirname(__dirname);
const machine = process.argv.includes('--json');
// Preserve the archived manifest. Pin each reviewed change and new helper separately.
const reviewed = {
  "clawd-with-bridge.ps1": "3F92653BD1F67A5CFB39DB3A8B61910E788F3B2E69EAD40ED27B7FFA9A858C94",
  "supervisor.ps1": "9DAF2FD6D0D4466243230D7290CF8CC322C5580A27DEE0F6B700777F2BBFD26B",
  "scripts/install-startup.ps1": "003A1CD67E28C3E35976CFA47D1805B84A7161396A31AE89B79FEA4224E46670",
  "scripts/uninstall-startup.ps1": "4535793CB7069BFEC011C08F3C77CFAADFF672F2770823AF739BA52A0B8626CA",
  "scripts/register-agent.cjs": "9D6C7E23EEC5FAE60B868832AAC24A34106CF04ED566078B8713B6ACCF17E3FC",
  "scripts/unregister-agent.cjs": "A79E498B83A9AFB216C7014E59FCAA55E9909ADE6378FAC3D8AD028CFBE242BC",
  "scripts/start-monitor.ps1": "B78A624AEFB6738D192F5A0CC1C816B1DED1A285291DA246E4DB0F1E53752D4A",
  "scripts/stop-monitor.ps1": "6C79468A507021B4F0E0546FE846ECE4AB2348E689C0718E1D1A0D197D028483",
  "scripts/bridge-config.cjs": "CBE1397CE1E0E7FD3EF27B9345D08E7A14A3B871CC2947215144F7F4F4F0E93C",
  "scripts/configure.cjs": "3678A0E507A3986D9C6FA8E208BF462BC69F4519CF2DA66F34FD405FCD7C4D51",
  "scripts/preferences.cjs": "FB1A152D093C53D745678E4975B5101A63650D1ED6584F8CD9B74584E82BB2C2"
};
const monitorHash = '3B6BFE6CE5BD8AFF056C072B08B44277B0B4F7AE5A0354B1124F73398B79CE81';
const root = fs.mkdtempSync(path.join(__dirname, '_run-'));
const at = name => path.join(root, name);
const read = name => fs.readFileSync(at(name), 'utf8').replace(/^\uFEFF/, '');
const json = name => JSON.parse(read(name));
const write = (name,obj) => fs.writeFileSync(at(name), JSON.stringify(obj));
const hash = file => crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex').toUpperCase();
const results = [];
const env = {
  SystemRoot: process.env.SystemRoot, WINDIR: process.env.WINDIR, ComSpec: process.env.ComSpec,
  Path: [path.dirname(process.execPath), path.join(process.env.SystemRoot,'System32'),
    path.join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0')].join(';'),
  PATHEXT: '.COM;.EXE;.BAT;.CMD', TEMP: root, TMP: root, BRIDGE_FIXTURE: root,
  USERPROFILE: root, HOME: root, APPDATA: at('AppData/Roaming'), LOCALAPPDATA: at('AppData/Local'),
  PSModulePath: path.join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0/Modules')
};
function child(exe,args,expectFailure=false) {
  const p = spawnSync(exe,args,{cwd:root,env,encoding:'utf8',windowsHide:true,timeout:60000});
  if (p.error) throw p.error;
  assert.equal(p.signal,null);
  if (!expectFailure) assert.equal(p.status,0,p.stderr || p.stdout);
  else assert.ok(p.status > 0, 'expected non-zero exit');
  return p;
}
function ps(name) {
  const p = child(path.join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0/powershell.exe'),
    ['-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',path.join(__dirname,'support',name)]);
  assert.equal(p.stderr,'','PowerShell stderr: '+p.stderr);
}
function check(group,name,fn,known=false) {
  let status = known ? 'REPRO' : 'PASS';
  try { fn(); }
  catch (e) { status='FAIL'; console.error(e.stack); }
  if(!machine) console.log(status,group,name);
  results.push({group,name,status});
}
function stage() {
  const manifest = path.join(repo,'FILE_MANIFEST.md');
  // The public source bundle carries the same 18 baseline hashes without private handover notes.
  const baseline = path.join(__dirname,'baseline-hashes.json');
  assert.equal(hash(baseline),'42FD03AEB5CD44567519BA29823F2CE77934E722E98EE903C240C139AFE90118');
  const original = JSON.parse(fs.readFileSync(baseline,'utf8'));
  assert.equal(Object.keys(original).length,18);
  if (fs.existsSync(manifest)) {
    assert.equal(hash(manifest),'4AB57EA42C7A455146216E7408373A6CC96972A43B79E9D66D7D5DEAD86F4FEC');
    const rows = fs.readFileSync(manifest,'utf8').split(/\r?\n/).map(line=>line.split('|').map(s=>s.trim()));
    const selected = rows.filter(row=>row[5] && /^.[A-F0-9]{64}.$/.test(row[5]) &&
      (row[3].startsWith('Live source copy') || row[1].includes('config.example.json')));
    assert.deepEqual(Object.fromEntries(selected.map(row=>[row[1].slice(1,-1),row[5].slice(1,-1)])),original);
  }
  const versions = {...original,...reviewed,'monitor.ps1':monitorHash};
  assert.equal(Object.keys(versions).length,21);
  if (!fs.existsSync(manifest)) delete versions['legacy/watchdog.ps1.deprecated'];
  for (const [file,expected] of Object.entries(versions)) {
    fs.mkdirSync(path.dirname(at(file)),{recursive:true});
    fs.copyFileSync(path.join(repo,file),at(file));
    assert.equal(hash(at(file)),expected,'Unreviewed version: '+file);
  }
  assert.equal(json('config.example.json').monitorVersion,'2.1.0');
  if(!machine) console.log('2.1.0 + GPT dedup + resource optimizations + packaging:',Object.keys(versions).length,'inputs verified');
}
try {
  stage();
  const ctx={assert,at,read,json,write,hash,child,check,ps,root};
  for (const group of ['catalog','monitor','lifecycle','registration']) {
    require('./'+group+'.cjs')(ctx);
  }
  const counts = Object.fromEntries(['PASS','REPRO','FAIL'].map(s=>[s, results.filter(r=>r.status===s).length]));
  if(machine) console.log(JSON.stringify({baseline:'2.1.0',monitorHash,counts,results}));
  else console.log('TOTAL',results.length,counts);
  if (!results.length || counts.FAIL || (counts.REPRO && process.argv.includes('--strict'))) process.exitCode=1;
} finally {
  assert.equal(path.dirname(root),__dirname);
  assert.match(path.basename(root),/^_run-[a-zA-Z0-9]+$/);
  assert.ok(fs.lstatSync(root).isDirectory() && fs.realpathSync(root)===path.join(fs.realpathSync(__dirname),path.basename(root)));
  fs.rmSync(root,{recursive:true,maxRetries:3});
}
