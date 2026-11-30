const {before,after,test}=require('node:test'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {createGrowthDatabase,fixture,submit}=require('./growth-fixture.cjs');
let db,pool;
before(async()=>{db=await createGrowthDatabase();pool=db.pool;});
after(async()=>{await db?.cleanup();});

const state=async(id)=>(await pool.query('SELECT lifecycle_state($1) s',[id])).rows[0].s;
const open=(id,actor='admin-1')=>pool.query('SELECT lifecycle_open_registration($1,$2) s',[id,actor]);
const confirm=(id,confirmed=true)=>pool.query('SELECT lifecycle_confirm_campaign($1,$2,$3) s',[id,'admin-1',confirmed]);
const gate=(id,user,method)=>pool.query('SELECT lifecycle_assert_registration_open($1,$2,$3)',[id,user,method]);
async function managed(overrides={},price=0){
 const f=await fixture(pool,overrides,{managed:true});
 await pool.query('UPDATE "TryOut" SET "solutionPrice"=$2 WHERE id=$1',[f.tryout,price]);
 return f;
}

test('registration defaults to the exam start instant; prize publication keeps its configured release schedule',async()=>{
 const opens=(await pool.query(`SELECT lifecycle_default_opens('2026-12-10 03:00'::timestamp) o,lifecycle_default_release('2026-12-10 06:00'::timestamp) r`)).rows[0];
 assert.equal(new Date(opens.o).toISOString(),'2026-12-10T03:00:00.000Z'); // exact exam start
 assert.equal(new Date(opens.r).toISOString(),'2026-12-11T01:00:00.000Z'); // 11 Dec 08:00 WIB
 // A start just after midnight WIB preserves the UTC instant.
 const edge=(await pool.query(`SELECT lifecycle_default_opens('2026-12-09 18:30'::timestamp) o`)).rows[0];
 assert.equal(new Date(edge.o).toISOString(),'2026-12-09T18:30:00.000Z');
});

test('registration opens automatically when the public exam starts and the campaign URL exists',async()=>{
 const f=await managed();
 const s=await state(f.tryout);
 assert.equal(s.registrationOpen,true);
 assert.equal(s.campaignPublished,false); // no confirmation or Open button required
 assert.equal((await submit(pool,f)).verification.status,'PENDING_VERIFICATION');
});

test('campaign and schedule gates apply to Free, Coin and Premium on managed and legacy tryouts',async()=>{
 for(const managedFlag of [false,true]) {
  const f=await fixture(pool,{campaignUrl:''},{managed:managedFlag});
  await pool.query('UPDATE "TryOut" SET "solutionPrice"=1 WHERE id=$1',[f.tryout]);
  await pool.query('SELECT lifecycle_row($1)',[f.tryout]);
  await pool.query('UPDATE "TryoutLifecycle" SET "coinEnabled"=true,"premiumEnabled"=true WHERE "tryoutId"=$1',[f.tryout]);
  for(const method of ['FREE','COIN','PREMIUM']) await assert.rejects(gate(f.tryout,f.user,method),/GROWTH_CLOSED/);
  assert.equal((await pool.query('SELECT growth_user_state($1,$2) s',[f.tryout,f.user])).rows[0].s.registrationPhase,'NOT_OPEN');
  await pool.query(`UPDATE "TryOut" SET "growthConfig"=jsonb_set("growthConfig",'{campaignUrl}','"https://www.instagram.com/p/NowLive/"'),"scheduledStart"=NOW() AT TIME ZONE 'UTC'+interval '1 hour' WHERE id=$1`,[f.tryout]);
  for(const method of ['FREE','COIN','PREMIUM']) await assert.rejects(gate(f.tryout,f.user,method),/GROWTH_CLOSED/);
  await pool.query(`UPDATE "TryOut" SET "scheduledStart"=NOW() AT TIME ZONE 'UTC'-interval '1 hour' WHERE id=$1`,[f.tryout]);
  for(const method of ['FREE','COIN','PREMIUM']) await gate(f.tryout,f.user,method);
  await pool.query(`UPDATE "TryOut" SET "scheduledEnd"=NOW() AT TIME ZONE 'UTC'-interval '1 second' WHERE id=$1`,[f.tryout]);
  for(const method of ['FREE','COIN','PREMIUM']) await assert.rejects(gate(f.tryout,f.user,method),/berakhir/);
 }
});

test('unavailable methods and an explicit admin closure remain enforced',async()=>{
 const f=await managed({},1);
 for(const method of ['FREE','COIN','PREMIUM']) await gate(f.tryout,f.user,method);
 await pool.query('UPDATE "TryoutLifecycle" SET "coinEnabled"=false WHERE "tryoutId"=$1',[f.tryout]);
 await assert.rejects(gate(f.tryout,f.user,'COIN'),/tidak tersedia/);
 await pool.query('SELECT lifecycle_close_registration($1,$2)',[f.tryout,'admin-1']);
 await assert.rejects(gate(f.tryout,f.user,'FREE'),/GROWTH_CLOSED/);
 await open(f.tryout); // reopening clears the explicit closure; no campaign confirmation needed
 await gate(f.tryout,f.user,'FREE');
});

test('already-registered participants keep access when registration closes',async()=>{
 const f=await managed();await confirm(f.tryout);await open(f.tryout);
 await pool.query('SELECT growth_admit($1,$2)',[f.tryout,f.user]);
 await pool.query('SELECT lifecycle_close_registration($1,$2)',[f.tryout,'admin-1']);
 await gate(f.tryout,f.user,'FREE');
 assert.equal((await submit(pool,f)),null);
});

test('registration method is recorded once; duplicates do not duplicate events',async()=>{
 const f=await managed({},100);await confirm(f.tryout);await open(f.tryout);
 for(let i=0;i<3;i++) await pool.query(`SELECT lifecycle_record_registration($1,$2,'COIN',100)`,[f.tryout,f.user]);
 const rows=(await pool.query('SELECT method,"coinAmount" FROM "TryoutRegistration" WHERE "tryoutId"=$1',[f.tryout])).rows;
 assert.deepEqual(rows,[{method:'COIN',coinAmount:100}]);
 assert.equal((await pool.query(`SELECT count(*)::int n FROM "TryoutRegistrationEvent" WHERE "tryoutId"=$1 AND type='REGISTERED'`,[f.tryout])).rows[0].n,1);
 assert.equal((await pool.query(`SELECT count(*)::int n FROM "TryoutGrowthEvent" WHERE "tryoutId"=$1 AND event='coin_registration_completed'`,[f.tryout])).rows[0].n,1);
 // A later upgrade never rewrites the original method.
 await pool.query(`SELECT lifecycle_record_registration($1,$2,'PREMIUM',0)`,[f.tryout,f.user]);
 assert.equal((await pool.query('SELECT method FROM "TryoutRegistration" WHERE "tryoutId"=$1',[f.tryout])).rows[0].method,'COIN');
});

test('free approval registers the participant as FREE and notifies once',async()=>{
 const f=await managed({manualVerification:true});await confirm(f.tryout);await open(f.tryout);
 const s=await submit(pool,f);
 const id=s.verification.id;
 await pool.query('SELECT growth_review($1,$2,$3,$4::jsonb)',[f.tryout,id,'admin-1',JSON.stringify({action:'APPROVE',version:s.verification.version,checklist:{follow:true,like:true,tag:true,repost:true,mention:true}})]);
 assert.equal((await pool.query('SELECT method FROM "TryoutRegistration" WHERE "tryoutId"=$1 AND "userId"=$2',[f.tryout,f.user])).rows[0].method,'FREE');
 const notes=(await pool.query(`SELECT title,message,href FROM "UserNotification" WHERE "userId"=$1`,[f.user])).rows;
 assert.equal(notes.length,1);assert.equal(notes[0].title,'Pendaftaran Disetujui');
 assert.equal(notes[0].message,'Pendaftaranmu untuk Test tryout telah disetujui.');
 assert.equal(notes[0].href,'/tryout/'+f.tryout);
});

test('lifecycle configuration validates schedule, prizes and uses optimistic versions',async()=>{
 const f=await managed();const s=await state(f.tryout);
 const update=(input)=>pool.query('SELECT lifecycle_update($1,$2,$3::jsonb) s',[f.tryout,'admin-1',JSON.stringify(input)]);
 await assert.rejects(update({freeEnabled:false}),/GROWTH_CONFLICT/); // version missing
 await assert.rejects(update({version:s.version,unknown:true}),/tidak dikenal/);
 await assert.rejects(update({version:s.version,registrationOpensAt:'2026-12-10T00:00:00Z',registrationClosesAt:'2026-12-09T00:00:00Z'}),/setelah pembukaan/);
 await assert.rejects(update({version:s.version,resultReleaseAt:'2000-01-01T00:00:00Z'}),/setelah periode ujian/);
 await assert.rejects(update({version:s.version,prizeWinnerCount:0}),/1-100/);
 await assert.rejects(update({version:s.version,prizeWinnerCount:3,prizeTiers:[{rank:4,amount:1000}]}),/peringkat 1-3/);
 await assert.rejects(update({version:s.version,prizeWinnerCount:3,prizeTiers:[{rank:1,amount:1000},{rank:1,amount:2000}]}),/tanpa duplikat/);
 await assert.rejects(update({version:s.version,prizeWinnerCount:3,prizeTiers:[{rank:1,amount:-5}]}),/bilangan bulat positif/);
 await assert.rejects(update({version:s.version,communityUrl:'javascript:alert(1)'}),/HTTPS/);
 await assert.rejects(update({version:s.version,freeEnabled:false,coinEnabled:false,premiumEnabled:false}),/minimal satu metode/);
 const ok=(await update({version:s.version,prizeEnabled:true,prizeWinnerCount:3,prizeTiers:[{rank:1,amount:500000},{rank:2,amount:300000},{rank:3,amount:200000}],communityUrl:'https://chat.whatsapp.com/Mine'})).rows[0].s;
 assert.equal(ok.prize.budget,1000000);assert.equal(ok.communityUrl,'https://chat.whatsapp.com/Mine');assert.equal(ok.version,s.version+1);
 await assert.rejects(update({version:s.version,prizeEnabled:false}),/GROWTH_CONFLICT/); // stale version
 const audit=(await pool.query('SELECT action FROM "TryoutLifecycleAudit" WHERE "tryoutId"=$1',[f.tryout])).rows.map(r=>r.action);
 assert.ok(audit.includes('UPDATE_CONFIG'));
});

test('legacy tryouts keep their previous behaviour until switched to managed',async()=>{
 const f=await fixture(pool); // legacy: open until the exam ends
 assert.equal((await state(f.tryout)).registrationOpen,true);
 assert.equal((await submit(pool,f)).verification.status,'PENDING_VERIFICATION');
 const s=await state(f.tryout);
 await pool.query('SELECT lifecycle_update($1,$2,$3::jsonb)',[f.tryout,'admin-1',JSON.stringify({version:s.version,managed:true})]);
 await assert.rejects(pool.query('SELECT lifecycle_update($1,$2,$3::jsonb)',[f.tryout,'admin-1',JSON.stringify({version:s.version+1,managed:false})]),/tidak dapat dinonaktifkan/);
});

test('attempt start and finish are captured as analytics events without breaking exams',async()=>{
 const f=await fixture(pool);
 const attempt=randomUUID();
 await pool.query(`INSERT INTO "TryOutAttempt"(id,"userId",try_out_id,status,total_score) VALUES ($1,$2,$3,'NOT_STARTED',0)`,[attempt,f.user,f.tryout]);
 await pool.query(`UPDATE "TryOutAttempt" SET status='IN_PROGRESS' WHERE id=$1`,[attempt]);
 await pool.query(`UPDATE "TryOutAttempt" SET status='FINISHED' WHERE id=$1`,[attempt]);
 await pool.query(`UPDATE "TryOutAttempt" SET status='FINISHED' WHERE id=$1`,[attempt]);
 const events=(await pool.query(`SELECT event FROM "TryoutGrowthEvent" WHERE "tryoutId"=$1 AND event IN ('tryout_started','tryout_completed') ORDER BY event`,[f.tryout])).rows.map(r=>r.event);
 assert.deepEqual(events,['tryout_completed','tryout_started']);
});
