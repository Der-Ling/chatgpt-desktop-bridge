'use strict';
module.exports=({assert,ps,json,check,read})=>{
  ps('lifecycle.ps1');
  const o=json('lifecycle.json');
  const eq=assert.deepEqual;
  const test=(name,fn,known)=>check('supervisor',name,fn,known);
  test('real simulated launch with finite stub and confirmed exit',()=>{
    ps('smoke.ps1');eq(read('smoke.txt'),'child-exited');
  });
  test('hidden launch from isolated root',()=>eq(o.launch,{hidden:true,file:true,cwd:true}));
  test('backoff 2s, doubles and caps',()=>eq([o.beforeBackoff,o.afterBackoff,o.backoff,o.cap],[1,2,4,300]));
  test('live instance suppresses duplicate and resets delay',()=>eq([o.noDuplicate,o.reset],[true,2]));
  test('missing process triggers new launch',()=>eq(o.restart,true));
  test('persistent manual stop marker',()=>eq(o.manualStarts,0));
  test('grace, cancellation and cooperative exit',()=>eq([o.graceAlive,o.cancelled,o.cleanExit],[true,true,true]));
  test('stale heartbeat, restart on next pass',()=>{eq(o.stale,{killed:[42],starts:0});eq(o.recovered,1);});
  test('missing heartbeat not detected after 600s',()=>eq(o.missing,{alive:true,starts:0,killed:[]}),true);
  test('stale PID cannot kill unrelated process',()=>eq(o.reused,[]));
  test('different PowerShell script not killed',()=>eq(o.foreignShell,[]));
  test('manual stop timeout preserves stop markers without killing',()=>eq(o.stopGuard,true));
  test('manual stop clears abandoned PID',()=>eq(o.staleCleanup,true));
  const startup=(name,fn)=>check('startup',name,fn);
  startup('quoted login and one-minute task',()=>{
    eq(o.installed.minutes,1);assert.match(o.installed.login,/^wscript.exe ".*clawd-with-bridge-launch\.vbs"$/);
    assert.match(o.installed.command,/^".*normal folder\\supervisor-launch\.vbs"$/);
  });
  startup('reinstall and repeated uninstall preserve original',()=>eq(o.restored,{task:false,login:'original'}));
  startup('fresh backup after uninstall',()=>eq(o.updated,'updated'));
  startup('absent login removed on uninstall',()=>eq(o.emptyLogin,null));
  startup('creation error leaves login intact',()=>eq(o.failed,{task:false,login:'original',message:'task failure'}));
  startup('login write failure rolls back new task',()=>eq(o.rollback,true));
  startup('delete failure reported',()=>eq(o.deleteFail,true));
  startup('external login changes preserved',()=>eq(o.external,'changed by user'));
  startup('foreign task retained',()=>eq(o.conflict,true));
};
