'use strict';
module.exports = ({assert,write,json,check,ps,at}) => {
  const specs=[];
  function scenario(group,name,frames,verify,known=false,config={}) {
    specs.push({group,name,verify,known,config,frames:frames.map((f,i)=>({
      at:i*2,mode:'切换模式，当前模式：ChatGPT',handle:100,process:123,doc:'Alpha',sidebar:[],
      runtime:{app:'clawd-on-desk',port:42123,ownerPid:110},...f
    }))});
  }
  const side=(name,id=1,label='处理中',depth=1)=>({name,id,label,depth});
  const work={stop:'停止'}, think={...work,think:'正在思考'};
  const posts=f=>f.requests.filter(r=>r.method==='Post').map(r=>r.body);
  const events=f=>posts(f).map(b=>b.event);
  const states=f=>f.sessions.map(s=>s.State).sort();
  const visible=f=>f.sessions.find(s=>s.Visible);
  const bg=f=>f.sessions.find(s=>!s.Visible);
  const eq=assert.deepEqual;

  scenario('uia','thinking, working, debounce, stop and resume',
    [think,work,{at:3},{at:3.69},{at:3.71},{...think,at:4}], f=>{
      eq(f.map(events),[['SessionStart','UserPromptSubmit'],['PreToolUse'],[],[],['Stop'],['UserPromptSubmit']]);
      eq(f.map(x=>visible(x).State),['thinking','working','working','working','attention','thinking']);
      eq(new Set(f.map(x=>x.visible)).size,1);
    });
  scenario('uia','disabled stop ignored, minimized active frame parsed',
    [{...think,disabled:true},{...think,minimized:true}],f=>{
      eq(states(f[0]),['idle']);eq(states(f[1]),['thinking']);eq(f.map(x=>x.poll),[3000,500]);
    });
  scenario('uia','English foreground rules vs diagnostic-only background',
    [{mode:'Switch mode, current mode: ChatGPT',stop:'Stop generating',think:'Reasoning',sidebar:[side('Beta',2,'Processing')]}],([f])=>{
      eq(states(f),['thinking']);eq(f.status.activeDetectionStrategy,'candidate-unverified');
      eq(f.diagnostic.reason,'unverified-running-indicator');eq(f.diagnostic.statusBarLabels,['Processing']);
    });
  scenario('uia','mode exit ends active sessions',[{...work,sidebar:[side('Beta')]},{mode:'切换模式，当前模式：Codex'}],([,f])=>{
    eq(events(f),['SessionEnd','SessionEnd']);eq(f.sessions,[]);eq(f.poll,3000);
  });
  scenario('uia','window replacement rebinds with fresh ID',[work,{...work,handle:101}],([a,b])=>{
    eq(events(b),['SessionEnd','SessionStart','PreToolUse']);assert.notEqual(a.visible,b.visible);
    eq(b.status.windowHandle,101);
  });
  scenario('uia','window disappears, waits, then reattaches',[work,{absent:true},think],([a,b,c])=>{
    eq(events(b),['SessionEnd']);eq(b.sessions,[]);eq(b.poll,5000);assert.notEqual(a.visible,c.visible);
    eq(states(c),['thinking']);
  });
  const empty={doc:'',mode:''};
  scenario('uia','empty tree cannot emit Stop',[work,empty,empty,think],([a,b,c,d])=>{
    eq(b.status.health,'UIA_DEGRADED');eq(c.status.uiaAvailable,false);eq(events(c),[]);
    eq(visible(c).State,'working');eq(d.visible,a.visible);eq(states(d),['thinking']);
    eq([a,b,c,d].map(f=>f.binds),[1,2,2,2]);
  });
  scenario('binding','stable root sees live controls and refreshes after 300s',
    [work,think,{...work,at:299},{...think,at:300}],f=>{
      eq(f.map(x=>x.binds),[1,1,1,2]);eq(new Set(f.map(x=>x.visible)).size,1);
      eq(f.map(x=>visible(x).State),['working','thinking','working','thinking']);
      eq(f.at(-1).status.uiaRootBinds,2);
    });
  scenario('binding','same handle new process retires previous identity',
    [work,{...think,process:234}],([a,b])=>{
      eq(b.binds,2);assert.notEqual(a.visible,b.visible);
      eq(events(b),['SessionEnd','SessionStart','UserPromptSubmit']);
    });
  const parallel={...work,sidebar:[side('Beta'),side('Gamma',2),side('Local',3)]};
  scenario('binding','provider replaced during parallel work',
    [parallel,{...parallel,generation:1},{...parallel,generation:1,minimized:true}],f=>{
      eq(f.map(x=>x.binds),[1,2,2]);eq(f[0].sessions.length,3);
      for(const x of f.slice(1)){eq(events(x),[]);eq(x.sessions.map(s=>s.SessionId).sort(),f[0].sessions.map(s=>s.SessionId).sort())}
    });
  for(const failAt of ['buttons','first','status','row']) {
    scenario('binding','retry before transitions on '+failAt,
      [parallel,{...parallel,failAt,failSearches:1}],([a,b])=>{
        eq(b.binds,2);eq(b.visible,a.visible);eq(events(b),[]);eq(b.status.backgroundRunning,2);
      });
  }
  scenario('binding','failed attempts preserve foreground and background until recovery',
    [parallel,{...parallel,failAt:'status',failSearches:2},parallel],([a,b,c])=>{
      eq(b.root,false);eq(b.status.health,'UIA_DEGRADED');eq(b.binds,2);eq(c.binds,3);
      eq(events(b),[]);eq(events(c),[]);eq(a.visible,c.visible);eq(c.status.backgroundRunning,2);
    });
  specs.at(-1).expectedErrors=1;
  scenario('binding','two disappearing rows do not retire parallel sessions',
    [parallel,{...parallel,failAt:'row',failSearches:2},parallel],([a,b,c])=>{
      eq(b.root,false);eq(b.binds,2);eq(c.binds,3);eq(events(b),[]);eq(events(c),[]);
      eq(a.visible,c.visible);eq(c.status.backgroundRunning,2);
    });
  specs.at(-1).expectedErrors=1;
  for(const fault of [{failBinds:2},{owner:321}]){
    scenario('binding','reject invalid root '+Object.keys(fault)[0],[{...work,...fault},work],([a,b])=>{
      eq(a.root,false);eq(a.binds,2);eq(events(a),[]);eq(b.binds,3);eq(states(b),['working']);
    });
    specs.at(-1).expectedErrors=1;
  }
  scenario('binding','empty tree retry throttle and clean recovery',
    [parallel,empty,empty,{...empty,at:31},{...empty,at:32},{...parallel,at:33}],f=>{
      eq(f.map(x=>x.binds),[1,2,2,2,3,3]);
      for(const x of f.slice(1)){eq(events(x),[]);eq(x.status.backgroundRunning,2)}
    });
  scenario('binding','sidebar remains live when minimized buttons disappear',
    [work,{...empty,minimized:true,sidebar:[side('Beta'),side('Local',2)]}],([a,b])=>{
      eq(a.visible,b.visible);eq(states(b),['working','working']);eq(bg(b).ThreadId,'b');
      eq(b.status.activeDetectionStrategy,'uia-sidebar-only');
    });
  scenario('uia','matching sidebar does not prevent foreground false stop',
    [work,{sidebar:[side('Alpha')]},{sidebar:[side('Alpha')]}],([,,f])=>{
      eq(events(f),['Stop']);eq(states(f),['attention']);
    },true);
  scenario('sessions','sidebar depth limit and normalized title dedup',
    [{sidebar:[side('Beta',1,'处理中',6),side(' Beta ',2),side('Gamma',3,'处理中',7),side('Alpha',4)]}],([f])=>{
      eq(f.status.backgroundRunning,1);eq(bg(f).ThreadId,'b');eq(states(f),['idle','working']);
    });
  scenario('sessions','two parallel tasks, loss, restart and cleanup',
    [{sidebar:[side('Beta'),side('Gamma',2)]},{sidebar:[side('Beta')]},
     {sidebar:[side('Gamma',2)]},{at:605,sidebar:[side('Gamma',2)]}],([a,b,c,d])=>{
      eq(a.status.backgroundRunning,2);eq(b.status.unknownSessions,1);eq(events(b),['AfterAgent']);
      eq(posts(b)[0].state,'idle');eq(events(c),['PreToolUse','AfterAgent']);
      eq(posts(c)[0].session_id,posts(b)[0].session_id);eq(events(d),['SessionEnd']);
      eq(d.status.backgroundRunning,1);
    });
  scenario('sessions','unknown retained exactly 600s and removed after',
    [{sidebar:[side('Beta')]},{},{at:602},{at:603}],([,b,c,d])=>{
      eq(bg(b).State,'unknown');eq(bg(c).SessionId,bg(b).SessionId);eq(events(d),['SessionEnd']);
      eq(d.status.backgroundSessions,0);
    });
  scenario('sessions','active switch preserves ID and unknown returns to attention',
    [work,{doc:'Beta',sidebar:[side('Alpha')]},{doc:'Beta'},{}],([a,b,c,d])=>{
      eq(bg(b).SessionId,a.visible);eq(bg(c).State,'unknown');eq(d.visible,a.visible);
      eq(events(d),['SessionEnd','Stop']);eq(states(d),['attention']);
    });
  scenario('sessions','local-only foreground and background suppressed',
    [{doc:'Local',sidebar:[side('Local')]},{doc:'Shared'}],([a,b])=>{
      eq(a.sessions,[]);eq(events(a),[]);eq(visible(b).ThreadId,'g');
    });
  scenario('sessions','unread local item survives local-only rename',
    [{sidebar:[side('未读Local')]},{doc:'Local',sidebar:[side('Local')]},{doc:'Local'},{doc:'Local',sidebar:[side('Local')]}],
    ([a,b,c,d])=>{
      eq(bg(a).ReportedTitle,'ChatGPT Desktop');eq(bg(b).Title,'Local');eq(b.visible,null);
      eq(bg(b).SessionId,bg(a).SessionId);eq(bg(c).State,'unknown');
      eq(events(d),['PreToolUse']);eq(bg(d).SessionId,bg(a).SessionId);
    },true);
  scenario('sessions','unknown title fallback and log redaction',
    [{doc:'Synthetic Secret',...work}],([f],t)=>{
      eq(visible(f).ThreadId,null);assert.ok(posts(f).every(b=>b.session_title==='ChatGPT Desktop'));
      assert.ok(!t.log.includes('Synthetic Secret'));
    });
  scenario('sessions','ordinary visible title normalized and reported',[{doc:' A\u200blpha  '}],([f])=>{
    eq(visible(f).ThreadId,'a');eq(posts(f)[0].session_title,'ChatGPT · Alpha');
  });
  scenario('sessions','expired cache keys removed even without a lookup',
    [{sidebar:Array.from({length:12},(_,i)=>side('Probe '+i,i+1))},{},{at:700}],([a,,c])=>{
      eq(a.cache,12);eq(c.status.backgroundSessions,0);eq(c.cache,0);
    });
  scenario('cache','30 second expiry and cache reset on window loss',
    [{sidebar:[side('Beta')]},{at:29},{at:30},{at:33,sidebar:[side('Gamma',2)]},{at:34,absent:true}],f=>{
      eq(f.map(x=>x.cache),[1,1,0,1,0]);eq(f.at(-1).root,false);
    });

  scenario('http','UTF-8 event schema, endpoint, and normal shutdown',[{doc:'中文测试',...work}],([f],t)=>{
    const r=f.requests[0];
    eq(r.uri,'http://127.0.0.1:42123/state');eq(r.type,'application/json');eq(r.timeout,3);
    assert.match(f.visible,/^chatgpt-desktop:[0-9a-f]{32}$/);
    eq(r.body,{agent_id:'synthetic-agent',session_id:f.visible,state:'idle',event:'SessionStart',session_title:'ChatGPT · 中文测试',platform:'desktop'});
    eq(t.final.map(x=>x.body.event),['SessionEnd']);eq(t.sessionsLeft,0);eq(t.pidLeft,false);
  });
  scenario('http','one failed attempt, 400ms retry and success',[{codes:[0,200]}],([f])=>{
    eq(events(f),['SessionStart','SessionStart']);eq(f.waits[0],400);eq(f.down,false);
    eq(visible(f).LastHttpStatus,200);
  });
  scenario('http','unavailable runtime, bad header, throttle, successful replay',
    [{...work,offline:true},{...work,header:'other'},{...work,at:3},{...work,at:4,header:'clawd-on-desk'}],([a,b,c,d])=>{
      eq(a.requests,[]);eq(a.status.health,'WAITING_FOR_CLAWD');eq(b.requests[0].method,'Get');
      eq(b.down,true);eq(c.requests,[]);eq(d.requests[0].method,'Get');eq(events(d),['SessionStart','PreToolUse']);
      eq(posts(d)[1].session_id,a.visible);eq(d.down,false);
    });
  scenario('http','runtime app and port validation',
    [{runtime:{app:'wrong',port:42123}},{runtime:{app:'clawd-on-desk',port:65536},...work}],f=>{
      for(const frame of f){eq(frame.requests,[]);eq(frame.down,true);}
    });
  scenario('http','owner change replays same session on new port',
    [think,{...think,runtime:{app:'clawd-on-desk',port:42124,ownerPid:111}}],([a,b])=>{
      eq(events(b),['SessionStart','UserPromptSubmit']);eq(a.visible,b.visible);
      assert.ok(b.requests.every(r=>r.uri==='http://127.0.0.1:42124/state'));
    });
  scenario('http','204 clears announcement flag despite possible drop',[{codes:[204]}],([f])=>{
    eq(visible(f).LastHttpStatus,204);eq(visible(f).NeedsAnnounce,false);eq(f.down,false);
  },true);
  scenario('http','lost foreground event masked by successful background post',
    [{codes:[0,0,200,200],sidebar:[side('Beta')]},{sidebar:[side('Beta')]}],([a,b])=>{
      eq(events(a),['SessionStart','SessionStart','SessionStart','PreToolUse']);
      eq(a.down,false);eq(visible(b).NeedsAnnounce,true);eq(b.requests,[]);
    },true);
  scenario('http','failed end removed before reconnect',[{}, {doc:'Beta',codes:[0,0,200]},{doc:'Beta'}],([a,b,c])=>{
    eq(events(b),['SessionEnd','SessionEnd','SessionStart']);eq(c.requests,[]);
    assert.ok(c.sessions.every(s=>s.SessionId!==a.visible));
  },true);
  scenario('diagnostics','status stale when window disappears',[think,{absent:true}],([a,b])=>{
    eq(b.sessions,[]);eq(b.status.visibleSessionId,a.visible);eq(b.status.health,'OK');
  },true);
  scenario('diagnostics','heartbeat and lower bounds for polling',
    [work,{mode:'Switch mode, current mode: Codex'},{absent:true}],f=>{
      eq(f.map(s=>s.poll),[200,500,1000]);assert.ok(f.every(s=>s.heartbeat));
    },false,{pollMilliseconds:5,idlePollMilliseconds:10,waitPollMilliseconds:15});

  scenario('config','monitor accepts UTF-8 BOM', [work],([f],trace)=>{
    eq(trace.configBom,true);eq(f.status.monitorVersion,'2.1.0');eq(states(f),['working']);
  });
  specs.at(-1).bom=true;
  scenario('config','empty version field uses legacy label',[{}],([f])=>{
    eq(f.status.monitorVersion,'2.0.0');
  },false,{monitorVersion:null});
  scenario('sessions','long stable task has no activity refresh at 301s',
    [work,{...work,at:301}],([a,b])=>{
      eq(events(a),['SessionStart','PreToolUse']);eq(states(b),['working']);eq(b.requests,[]);
    },true);
  scenario('sessions','same-title sidebar controls collapse into one session',
    [{sidebar:[side('D UP',1),side('D UP',2)]}],([f])=>{
      eq(f.status.backgroundRunning,1);eq(bg(f).ThreadId,'d6');eq(bg(f).SidebarRuntimeId,'7,1');
    },true);
  scenario('sessions','missing document skips background scan even with active sidebar',
    [{doc:'',sidebar:[side('Beta')]}],([f])=>{
      eq(f.mode,'ChatGPT');eq(f.sessions,[]);eq(f.requests,[]);eq(f.statusWritten,false);
    },true);
  scenario('sessions','forty activity cycles reuse one identity without duplicate starts',
    Array.from({length:40},(_,i)=>[{...work,at:i*4},{at:i*4+1},{at:i*4+2}]).flat(),(frames,t)=>{
      eq(new Set(frames.map(f=>f.visible)).size,1);
      const stream=frames.flatMap(events);
      eq(stream,['SessionStart',...Array.from({length:40},()=>['PreToolUse','Stop']).flat()]);
      eq(t.final.map(r=>r.body.event),['SessionEnd']);eq(t.sessionsLeft,0);
    });
  scenario('http','two unavailable responses then health check and replay',
    [{codes:[503,503]},{}],([a,b])=>{
      eq(a.status.health,'RECONNECTING');eq(a.requests.map(x=>x.code),[503,503]);
      eq(b.requests.map(r=>r.method),['Get','Post']);eq(events(b),['SessionStart']);
      eq(visible(b).NeedsAnnounce,false);
    });

  // These scenarios use an independent catalog. Only Sample is newly created
  // relative to the simulated clock (10000). Older threads can run in parallel.
  const {DatabaseSync}=require('node:sqlite');
  const fresh=new DatabaseSync(at('fresh.db'));
  try {
    fresh.exec('CREATE TABLE local_thread_catalog(thread_id TEXT PRIMARY KEY,display_title TEXT,source_created_at INTEGER,source_updated_at INTEGER,chatgpt_async_status TEXT,source_kind TEXT)');
    const insert=fresh.prepare('INSERT INTO local_thread_catalog VALUES (?,?,?,?,?,?)');
    for(const [id,title,time,kind='chatgpt'] of [
      ['only','Sample',9998],['b','Beta',900],['c','Gamma',901],
      ['literal','未读Beta',902],['local','Local',903,'codex']
    ]) insert.run(id,title,time,time,'synthetic',kind);
  } finally { fresh.close(); }
  function dedup(name,frames,verify) {
    scenario('dedup',name,frames,verify);
    specs.at(-1).freshCatalog=true;
  }
  const active=f=>f.sessions.filter(s=>['working','thinking'].includes(s.State));
  const starts=frames=>frames.flatMap(posts).filter(p=>p.event==='SessionStart').map(p=>p.session_id);
  function oneConversation(frames,trace) {
    const id=frames[0].visible;
    assert.ok(id);
    eq(starts(frames),[id]);
    for(const f of frames) {
      eq(f.visible,id);eq(f.sessions.length,1);
      for (const post of posts(f)) eq(post.session_id,id);
    }
    eq(trace.final.map(r=>[r.body.event,r.body.session_id]),[['SessionEnd',id]]);
  }
  for(const [doc,label] of [['New chat','Sample'],['新聊天','DraftA'],['ChatGPT','DraftB']]) {
    dedup('title converges from '+doc+' / '+label,[
      {doc},{doc,...think,sidebar:[side(label)]},{doc:'Sample',...work,sidebar:[side('Sample')]},
      {doc:'Sample'},{doc:'Sample'}
    ],(frames,t)=>{
      oneConversation(frames,t);
      eq(frames.flatMap(events),['SessionStart','UserPromptSubmit','PreToolUse','Stop']);
      eq(visible(frames[2]).ThreadId,'only');
    });
  }
  dedup('sidebar updates before Stop appears',[
    {doc:'New chat',sidebar:[side('DraftA')]},
    {doc:'New chat',...work,sidebar:[side('Sample')]},
    {doc:'Sample',...work,sidebar:[side('Sample')]}
  ],oneConversation);
  dedup('unread prefix then normal label',[
    {doc:'Sample',...work,sidebar:[side('未读Sample')]},
    {doc:'Sample',...work,sidebar:[side('Sample')]}
  ],oneConversation);
  dedup('literal unread-prefixed GPT title is distinct',[
    {doc:'Beta',...work,sidebar:[side('未读Beta'),side('Beta',2)]}
  ],([f])=>{eq(active(f).length,2);eq(bg(f).ThreadId,'literal');});
  dedup('new foreground plus two independent GPTs and local Codex',[
    {doc:'New chat',...work,sidebar:[side('Beta'),side('Gamma',2),side('Sample',3),side('Local',4)]},
    {doc:'Sample',...think,sidebar:[side('Gamma',2),side('Beta'),side('Sample',3),side('Local',4)]},
    {doc:'Beta',...work,sidebar:[side('Sample',3),side('Gamma',2),side('Beta')]},
    {doc:'Local',...work,sidebar:[side('Sample',3),side('Gamma',2),side('Beta'),side('Local',4)]}
  ],frames=>{
    eq(frames.map(f=>active(f).length),[3,3,3,3]);eq(starts(frames).length,3);
    eq(frames[3].visible,null);
    eq(frames[2].visible,frames[0].sessions.find(s=>s.ThreadId==='b').SessionId);
    for(const f of frames) eq(active(f).map(s=>s.SessionId).sort(),starts(frames).sort());
  });
  dedup('previously tracked recent task remains separate while new title loads',[
    {doc:'Beta',sidebar:[side('Sample')]},
    {doc:'ChatGPT',...work,sidebar:[side('Sample')]},
    {doc:'Fresh',...work,sidebar:[side('Sample')]}
  ],([a,b,c])=>{
    eq(active(b).length,2);eq(bg(b).SessionId,bg(a).SessionId);eq(bg(c).SessionId,bg(a).SessionId);
    assert.notEqual(visible(b).ThreadId,bg(b).ThreadId);
  });
  dedup('unknown independent task released after bounded wait',[
    {doc:'New chat',...work,sidebar:[side('Other')]},
    {doc:'New chat',...work,at:5,sidebar:[side('Other')]},
    {doc:'Sample',...work,at:6,sidebar:[side('Other')]}
  ],([a,b,c])=>{
    eq(active(a).length,1);eq(active(b).length,2);eq(active(c).length,2);
    eq(bg(c).SessionId,bg(b).SessionId);
  });
  dedup('late convergence retires only duplicate and does not replay it',[
    {doc:'New chat',...work,sidebar:[side('Draft'),side('Beta',2)]},
    {doc:'New chat',...work,at:5,sidebar:[side('Draft'),side('Beta',2)]},
    {doc:'Sample',...work,at:6,sidebar:[side('Sample'),side('Beta',2)]},
    {doc:'Sample',...work,at:7,sidebar:[side('Sample'),side('Beta',2)],
      runtime:{app:'clawd-on-desk',port:42124,ownerPid:111}}
  ],([a,b,c,d])=>{
    eq(active(b).length,3);eq(active(c).length,2);
    const dup=b.sessions.find(s=>s.Title==='Draft').SessionId;
    eq(posts(c).map(p=>[p.event,p.session_id]),[['SessionEnd',dup]]);
    eq(c.visible,a.visible);eq(bg(c).SessionId,bg(a).SessionId);
    eq(starts([d]).sort(),[a.visible,bg(a).SessionId].sort());
  });
  const selected=name=>({...side(name),selected:true});
  dedup('selected temporary label remains one task beyond timeout',[
    {doc:'New chat',...think,sidebar:[selected('Draft')]},
    {doc:'New chat',...work,at:16,sidebar:[selected('Draft')]},
    {doc:'Sample',...work,at:17,sidebar:[side('Sample')]}
  ],oneConversation);
  dedup('selection leaves newly-created and unindexed peers running immediately',[
    {doc:'New chat',...work,sidebar:[selected('Draft'),side('Sample',2),side('Unknown',3),side('Local',4)]},
    {doc:'New chat',...work,sidebar:[side('Sample',2),side('Unknown',3),selected('Draft')]}
  ],frames=>{
    eq(starts(frames).length,3);
    for (const f of frames) eq(active(f).map(s=>s.Title).sort(),['New chat','Sample','Unknown']);
  });
  dedup('Document catches up one scan before sidebar rename',[
    {doc:'New chat',...work,sidebar:[side('Draft')]},
    {doc:'Sample',...work,at:1,sidebar:[side('Draft')]},
    {doc:'Sample',...work,at:2,sidebar:[side('Sample')]}
  ],oneConversation);
  dedup('reused UIA row cannot hide a distinct catalog thread',[
    {doc:'Sample',...work,sidebar:[side('Sample')]},
    {doc:'Sample',...work,sidebar:[side('Beta')]},
    {doc:'Sample',...work,sidebar:[side('Beta'),side('Sample',2)]}
  ],([a,b,c])=>{
    eq(active(b).length,2);eq(active(c).length,2);
    eq(bg(b).ThreadId,'b');eq(bg(c).SessionId,bg(b).SessionId);eq(c.visible,a.visible);
  });
  dedup('late exact thread match cleans up even after sidebar rebuild',[
    {doc:'New chat',...work,sidebar:[side('Sample')]},
    {doc:'New chat',...work,at:5,sidebar:[side('Sample')]},
    {doc:'Sample',...work,at:6,sidebar:[side('Sample',88)]}
  ],([a,b,c])=>{
    eq(active(b).length,2);eq(c.visible,a.visible);eq(c.sessions.length,1);
    eq(posts(c).map(p=>[p.event,p.session_id]),[['SessionEnd',bg(b).SessionId]]);
  });
  dedup('switch back to previously tracked recent GPT keeps its original ID',[
    {doc:'Beta',...work,sidebar:[side('Sample')]},
    {doc:'New chat',...work,sidebar:[side('Sample'),side('Beta',2)]},
    {doc:'Sample',...work,sidebar:[side('Sample'),side('Beta',2)]}
  ],([a,b,c])=>{
    eq(active(b).length,3);eq(c.visible,bg(a).SessionId);
    eq(c.sessions.find(s=>s.ThreadId==='b').SessionId,a.visible);
    eq(active(c).length,2);
  });
  dedup('independent background task is not lost when user opens local Codex',[
    {doc:'Sample',...work,sidebar:[side('Beta'),side('Local',2)]},
    {doc:'Local',...work,sidebar:[side('Beta'),side('Local',2),side('Sample',3)]},
    {doc:'Sample',...work,sidebar:[side('Beta'),side('Local',2)]}
  ],frames=>{
    eq(starts(frames).length,2);eq(frames[1].visible,null);
    eq(frames[0].visible,frames[2].visible);
    for(const f of frames) eq(active(f).map(s=>s.ThreadId).sort(),['b','only']);
  });
  dedup('recycled background row hands off to visible without two active owners',[
    {doc:'Sample',...work,sidebar:[side('Beta')]},
    {doc:'Sample',...work,sidebar:[side('Sample')]},
    {doc:'Sample',...work,sidebar:[side('Sample'),side('Beta',2)]}
  ],([a,b,c])=>{
    eq(active(b).length,1);eq(bg(b).State,'unknown');eq(bg(b).ThreadId,'b');
    eq(events(b),['AfterAgent']);eq(active(c).length,2);eq(bg(a).SessionId,bg(c).SessionId);
  });
  dedup('two running backgrounds retain their IDs when rows swap',[
    {doc:'Sample',...work,sidebar:[side('Beta'),side('Gamma',2)]},
    {doc:'Sample',...work,sidebar:[side('Beta',2),side('Gamma')]}
  ],([a,b])=>{
    eq(events(b),[]);eq(active(b).length,3);
    for(const s of a.sessions) eq(b.sessions.find(p=>p.ThreadId===s.ThreadId).SessionId,s.SessionId);
  });
  dedup('ordinary visible title with selected transient row',[
    {doc:'Sample',...work,sidebar:[selected('Draft')]},
    {doc:'Sample',...work,sidebar:[side('Sample')]}
  ],oneConversation);
  write('frames.json',specs);
  ps('monitor.ps1');
  const traces=json('traces.json');
  for(const spec of specs) check(spec.group,spec.name,()=>{
    const trace=traces[spec.name];
    eq(trace.frames.length,spec.frames.length);
    eq(trace.rootLeft,false);eq(trace.cacheLeft,0);
    for(const f of trace.frames){eq(f.cache,f.order);assert.ok(f.cache<=256)}
    spec.verify(trace.frames,trace);
  },spec.known);
};
