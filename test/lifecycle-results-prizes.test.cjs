const {before,after,test}=require('node:test'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {createGrowthDatabase}=require('./growth-fixture.cjs');
let db,pool;
before(async()=>{db=await createGrowthDatabase();pool=db.pool;});
after(async()=>{await db?.cleanup();});

const provider=['GOPAY','OVO','DANA'];
async function user(extra={}){
 const id=randomUUID();
 await pool.query('INSERT INTO "user"(id,name,email,"isPremium") VALUES ($1,$2,$3,$4)',[id,'Peserta '+id.slice(0,4),id+'@test.invalid',Boolean(extra.premium)]);
 return id;
}
/** Managed tryout whose exam has ended; participants finish before the end. */
async function ended({price=100,winners=3,tiers=[500000,300000,200000],prize=true}={}){
 const id=randomUUID();
 await pool.query(`INSERT INTO "TryOut"(id,title,"solutionPrice","scheduledStart","scheduledEnd","growthConfig","growthVersion")
  VALUES ($1,'Tryout Final',$2,(NOW() AT TIME ZONE 'UTC')-interval '3 days',(NOW() AT TIME ZONE 'UTC')-interval '1 hour',growth_validate_config('{"campaignUrl":"https://www.instagram.com/p/X/"}'::jsonb),1)`,[id,price]);
 await pool.query('SELECT lifecycle_row($1)',[id]);
 if(prize){
  const v=(await pool.query('SELECT version FROM "TryoutLifecycle" WHERE "tryoutId"=$1',[id])).rows[0].version;
  await pool.query('SELECT lifecycle_update($1,$2,$3::jsonb)',[id,'admin-1',JSON.stringify({version:v,prizeEnabled:true,prizeWinnerCount:winners,
   prizeTiers:tiers.map((amount,index)=>({rank:index+1,amount}))})]);
 }
 return id;
}
async function participant(tryout,score,{finishedMinutesAgo=120,method='FREE',premium=false,status='FINISHED'}={}){
 const u=await user({premium});
 await pool.query(`INSERT INTO "TryOutAttempt"(id,"userId",try_out_id,status,total_score,started_at,finished_at)
  VALUES ($1,$2,$3,$4,$5,NOW() AT TIME ZONE 'UTC'-interval '5 hours',NOW() AT TIME ZONE 'UTC'-($6::text||' minutes')::interval)`,[randomUUID(),u,tryout,status,score,finishedMinutesAgo]);
 await pool.query('SELECT lifecycle_record_registration($1,$2,$3,0)',[tryout,u,method]);
 if(method==='COIN') await pool.query('INSERT INTO "UnlockedSolution"(id,"userId","tryOutId") VALUES ($1,$2,$3)',[randomUUID(),u,tryout]);
 return u;
}
const publish=(id,force=false)=>pool.query('SELECT lifecycle_publish_results($1,$2,$3) r',[id,'admin-1',force]);
const claim=(tryout,u,input)=>pool.query('SELECT prize_claim_submit($1,$2,$3::jsonb) c',[tryout,u,JSON.stringify({requestKey:randomUUID(),...input})]);
const good={provider:'GOPAY',accountNumber:'081234567890',accountHolderName:'Siti Nurhaliza'};

test('results open automatically at exam end; free paid-tryout participants still lack discussion access',async()=>{
 const t=await ended();const a=await participant(t,900);
 assert.equal((await pool.query('SELECT lifecycle_results_available($1) r',[t])).rows[0].r,true);
 assert.equal((await pool.query('SELECT count(*)::int n FROM lifecycle_ranking($1)',[t])).rows[0].n,1);
 assert.equal((await pool.query('SELECT lifecycle_discussion_access($1,$2) r',[t,a])).rows[0].r,false);
 await publish(t);
 assert.equal((await pool.query('SELECT lifecycle_results_available($1) r',[t])).rows[0].r,true);
 assert.equal((await pool.query('SELECT count(*)::int n FROM lifecycle_ranking($1)',[t])).rows[0].n,1);
});

test('readiness blocks publishing before the exam ends, with active attempts, or with an incomplete prize plan',async()=>{
 const notEnded=await ended();
 await pool.query(`UPDATE "TryOut" SET "scheduledEnd"=NOW() AT TIME ZONE 'UTC'+interval '1 day' WHERE id=$1`,[notEnded]);
 await assert.rejects(publish(notEnded),/belum berakhir/);
 const active=await ended();await participant(active,800);await participant(active,0,{status:'IN_PROGRESS'});
 await assert.rejects(publish(active),/sedang mengerjakan/);
 await publish(active,true);
 const incomplete=await ended({tiers:[500000]});
 await assert.rejects(publish(incomplete),/peringkat 1-3/);
 const readiness=(await pool.query('SELECT lifecycle_readiness($1) r',[incomplete])).rows[0].r;
 assert.equal(readiness.prizeValid,false);assert.equal(readiness.ready,false);
});

test('final ranking is deterministic and identical for every registration method',async()=>{
 const t=await ended();
 const free=await participant(t,900,{method:'FREE',finishedMinutesAgo:100});
 const coin=await participant(t,900,{method:'COIN',finishedMinutesAgo:200}); // tie: earlier finish ranks first
 const premium=await participant(t,950,{method:'PREMIUM',premium:true});
 const low=await participant(t,500,{method:'FREE'});
 await publish(t);
 const rows=(await pool.query('SELECT user_id,rank,score,method FROM lifecycle_ranking($1) ORDER BY rank',[t])).rows;
 assert.deepEqual(rows.map(r=>r.user_id),[premium,coin,free,low]);
 assert.deepEqual(rows.map(r=>r.rank),[1,2,3,4]);
 // Re-ranking later cannot change the finalized snapshot.
 await pool.query('UPDATE "TryOutAttempt" SET total_score=1 WHERE "userId"=$1 AND try_out_id=$2',[premium,t]);
 assert.equal((await pool.query('SELECT user_id FROM lifecycle_ranking($1) WHERE rank=1',[t])).rows[0].user_id,premium);
});

test('late finishers, sandbox and banned users are not ranked',async()=>{
 const t=await ended();const ok=await participant(t,700);
 await participant(t,999,{finishedMinutesAgo:-30}); // finished after the end
 const sandbox=await participant(t,998);await pool.query('UPDATE "user" SET "isSandbox"=true WHERE id=$1',[sandbox]);
 const banned=await participant(t,997);await pool.query('UPDATE "user" SET "isBanned"=true WHERE id=$1',[banned]);
 await publish(t);
 assert.deepEqual((await pool.query('SELECT user_id FROM lifecycle_ranking($1)',[t])).rows.map(r=>r.user_id),[ok]);
});

test('prize winners are exactly the configured count and amounts come from the tiers',async()=>{
 const t=await ended({winners:3});
 const users=[];for(let i=0;i<6;i++) users.push(await participant(t,900-i*10,{method:['FREE','COIN','PREMIUM'][i%3],premium:i%3===2}));
 const result=(await publish(t)).rows[0].r;
 assert.equal(result.winners,3);assert.equal(result.ranked,6);
 const claims=(await pool.query('SELECT "userId",rank,"prizeAmount"::int a,status FROM "TryoutPrizeClaim" WHERE "tryoutId"=$1 ORDER BY rank',[t])).rows;
 assert.deepEqual(claims.map(c=>[c.userId,c.rank,c.a,c.status]),[[users[0],1,500000,'UNCLAIMED'],[users[1],2,300000,'UNCLAIMED'],[users[2],3,200000,'UNCLAIMED']]);
 await assert.rejects(publish(t),/sudah dipublikasikan/);
 assert.equal((await pool.query('SELECT count(*)::int n FROM "TryoutPrizeClaim" WHERE "tryoutId"=$1',[t])).rows[0].n,3);
 await assert.rejects(pool.query('SELECT lifecycle_update($1,$2,$3::jsonb)',[t,'admin-1',JSON.stringify({version:99,prizeWinnerCount:5})]),/GROWTH_CONFLICT/);
});

test('publishing notifies participants and winners exactly once',async()=>{
 const t=await ended({winners:2,tiers:[100000,50000]});
 const a=await participant(t,900),b=await participant(t,800),c=await participant(t,700);
 await publish(t);
 const byUser=async(u)=>(await pool.query('SELECT type,title,message,href FROM "UserNotification" WHERE "userId"=$1 ORDER BY type',[u])).rows;
 const first=await byUser(a);
 assert.deepEqual(first.map(n=>n.type),['PRIZE_WINNER','RESULTS_RELEASED']);
 assert.equal(first[0].title,'Selamat, Kamu Masuk 2 Besar!');
 assert.equal(first[1].title,'Hasil Tryout Sudah Tersedia!');assert.equal(first[1].message,'Skor IRT dan ranking Tryout Final sudah bisa kamu lihat.');
 assert.deepEqual((await byUser(c)).map(n=>n.type),['RESULTS_RELEASED']);
 assert.equal((await byUser(b)).length,2);
 await pool.query(`SELECT notify_user($1,'RESULTS_RELEASED','x','y','/z',$2)`,[a,'results:'+t+':'+a]); // retry is a no-op
 assert.equal((await byUser(a)).length,2);
});

test('discussion entitlements: free gets none automatically; coin and premium do; fully free opens for all registered',async()=>{
 const t=await ended({prize:false});
 const free=await participant(t,500,{method:'FREE'}),coin=await participant(t,500,{method:'COIN'}),premium=await participant(t,500,{method:'PREMIUM',premium:true});
 const outsider=await user();
 const access=async(u)=>(await pool.query('SELECT lifecycle_discussion_access($1,$2) r',[t,u])).rows[0].r;
 assert.equal(await access(coin),true);await publish(t); // access already opens at period end
 assert.deepEqual([await access(free),await access(coin),await access(premium),await access(outsider)],[false,true,true,false]);
 // Expired premium loses the entitlement; the stored registration method is preserved.
 await pool.query(`UPDATE "user" SET "premiumExpiresAt"=NOW() AT TIME ZONE 'UTC'-interval '1 day' WHERE id=$1`,[premium]);
 assert.equal(await access(premium),false);
 assert.equal((await pool.query('SELECT method FROM "TryoutRegistration" WHERE "userId"=$1',[premium])).rows[0].method,'PREMIUM');
 // Fully free: all registered participants (not outsiders).
 await pool.query('UPDATE "TryoutLifecycle" SET "fullyFree"=true WHERE "tryoutId"=$1',[t]);
 assert.deepEqual([await access(free),await access(premium),await access(outsider)],[true,true,false]);
 const zero=await ended({price:0,prize:false});const registered=await participant(zero,400);await publish(zero);
 assert.equal((await pool.query('SELECT lifecycle_discussion_access($1,$2) r',[zero,registered])).rows[0].r,true);
});

test('only winners can claim; data is validated; duplicates and amount tampering are impossible',async()=>{
 const t=await ended({winners:2,tiers:[100000,50000]});
 const w1=await participant(t,900),w2=await participant(t,800),loser=await participant(t,700);
 await assert.rejects(claim(t,w1,good),/tidak memenuhi syarat/); // before publication no claim row exists
 await publish(t);
 await assert.rejects(claim(t,loser,good),/tidak memenuhi syarat/);
 await assert.rejects(claim(t,w1,{...good,provider:'PAYPAL'}),/GoPay, OVO, atau DANA/);
 await assert.rejects(claim(t,w1,{...good,accountNumber:'12345'}),/nomor e-wallet yang valid/);
 await assert.rejects(claim(t,w1,{...good,accountNumber:'0812abc'}),/nomor e-wallet yang valid/);
 await assert.rejects(claim(t,w1,{...good,accountHolderName:'1'}),/nama pemilik/i);
 await assert.rejects(claim(t,w1,{...good,requestKey:'bad'}),/Identitas pengajuan/);
 // Client-supplied amount/rank are ignored: only whitelisted fields are read.
 const request=randomUUID();
 const ok=(await claim(t,w1,{...good,accountNumber:'+62 812-3456-7890',amount:99999999,rank:9,requestKey:request})).rows[0].c;
 assert.equal(ok.status,'PENDING_TRANSFER');assert.equal(ok.amount,100000);assert.equal(ok.rank,1);
 assert.equal(ok.accountNumber,'08******7890'); // masked in responses
 const stored=(await pool.query('SELECT "accountNumber" n FROM "TryoutPrizeClaim" WHERE "userId"=$1',[w1])).rows[0].n;
 assert.equal(stored,'081234567890');
 // Idempotent retry of the same request; a different request is a conflict (duplicate claim).
 assert.equal((await claim(t,w1,{...good,requestKey:request})).rows[0].c.status,'PENDING_TRANSFER');
 await assert.rejects(claim(t,w1,{...good,provider:'OVO'}),/sudah diklaim/);
 assert.equal((await pool.query('SELECT count(*)::int n FROM "TryoutPrizeClaimHistory" WHERE "claimId"=$1',[ok.claimId])).rows[0].n,1);
 assert.equal((await pool.query(`SELECT count(*)::int n FROM "UserNotification" WHERE "userId"=$1 AND type='PRIZE_CLAIM_CONFIRMED'`,[w1])).rows[0].n,1);
 // Claims can be switched off.
 await pool.query('UPDATE "TryoutLifecycle" SET "prizeClaimOpen"=false WHERE "tryoutId"=$1',[t]);
 await assert.rejects(claim(t,w2,good),/belum tersedia/);
});

test('every e-wallet provider is accepted',async()=>{
 const t=await ended({winners:3});
 const users=[];for(let i=0;i<3;i++) users.push(await participant(t,900-i));
 await publish(t);
 for(let i=0;i<3;i++) assert.equal((await claim(t,users[i],{...good,provider:provider[i]})).rows[0].c.provider,provider[i]);
});

test('transfer deadline is fifteen business days in Asia/Jakarta, excluding weekends and configured holidays',async()=>{
 const deadline=async(iso,days=15)=>(await pool.query('SELECT prize_add_business_days($1::timestamptz,$2) d',[iso,days])).rows[0].d;
 // Friday 4 Dec 2026 10:00 WIB -> 15 business days later = Friday 25 Dec, end of day WIB.
 assert.equal(new Date(await deadline('2026-12-04T10:00:00+07:00')).toISOString(),'2026-12-25T16:59:59.999Z');
 assert.equal(new Date(await deadline('2026-12-04T10:00:00+07:00',1)).toISOString(),'2026-12-07T16:59:59.999Z'); // skips the weekend
 // Saturday claim counts from the next business day.
 assert.equal(new Date(await deadline('2026-12-05T10:00:00+07:00',1)).toISOString(),'2026-12-07T16:59:59.999Z');
 // 23:30 UTC on Thursday is already Friday in Jakarta.
 assert.equal(new Date(await deadline('2026-12-03T23:30:00Z',1)).toISOString(),'2026-12-07T16:59:59.999Z');
 await pool.query(`INSERT INTO "PublicHoliday"(date,name) VALUES ('2026-12-25','Hari Natal')`);
 assert.equal(new Date(await deadline('2026-12-04T10:00:00+07:00')).toISOString(),'2026-12-28T16:59:59.999Z');
 await pool.query(`DELETE FROM "PublicHoliday"`);
});

test('administrator payout confirmation is single-shot, audited, versioned and notifies the participant',async()=>{
 const t=await ended({winners:1,tiers:[250000]});const w=await participant(t,900);
 await publish(t);
 const id=(await pool.query('SELECT id FROM "TryoutPrizeClaim" WHERE "userId"=$1',[w])).rows[0].id;
 const mark=(input)=>pool.query('SELECT prize_mark_transferred($1,$2,$3::jsonb) c',[id,'admin-1',JSON.stringify(input)]);
 await assert.rejects(mark({version:1}),/GROWTH_CONFLICT/); // unclaimed claims cannot be paid out
 await claim(t,w,{...good,provider:'DANA'});
 const version=(await pool.query('SELECT version FROM "TryoutPrizeClaim" WHERE id=$1',[id])).rows[0].version;
 await assert.rejects(mark({version:version-1}),/GROWTH_CONFLICT/);
 await assert.rejects(mark({version,amount:-1}),/Nominal transfer/);
 await assert.rejects(mark({version,receiptUrl:'http://insecure.example'}),/HTTPS/);
 await assert.rejects(mark({version,transferDate:new Date(Date.now()+86400000).toISOString()}),/Tanggal transfer/);
 const done=(await mark({version,reference:'TRX-001',receiptUrl:'https://example.com/receipt/1'})).rows[0].c;
 assert.equal(done.status,'TRANSFERRED');assert.equal(done.transferredAmount,250000);
 const row=(await pool.query('SELECT "transferredBy","transactionReference","transferCompletedAt" FROM "TryoutPrizeClaim" WHERE id=$1',[id])).rows[0];
 assert.equal(row.transferredBy,'admin-1');assert.equal(row.transactionReference,'TRX-001');assert.ok(row.transferCompletedAt);
 await assert.rejects(mark({version:version+1}),/GROWTH_CONFLICT/); // no duplicate payout confirmation
 await assert.rejects(pool.query('SELECT prize_mark_failed($1,$2,$3::jsonb)',[id,'admin-1',JSON.stringify({version:version+1,reason:'oops'})]),/GROWTH_CONFLICT/);
 const note=(await pool.query(`SELECT title,message FROM "UserNotification" WHERE "userId"=$1 AND type='PRIZE_TRANSFERRED'`,[w])).rows;
 assert.equal(note.length,1);assert.equal(note[0].title,'Hadiah Telah Ditransfer!');
 assert.equal(note[0].message,'Hadiah sebesar Rp 250.000 untuk Tryout Final telah ditransfer ke akun DANA kamu.');
 const actions=(await pool.query('SELECT action FROM "TryoutPrizeClaimHistory" WHERE "claimId"=$1 ORDER BY "createdAt",id',[id])).rows.map(r=>r.action);
 assert.deepEqual(actions,['CLAIMED','TRANSFERRED']);
 const events=(await pool.query(`SELECT event FROM "TryoutGrowthEvent" WHERE "tryoutId"=$1 AND event LIKE 'prize_%' ORDER BY event`,[t])).rows.map(r=>r.event);
 assert.deepEqual(events,['prize_claim_completed','prize_transferred']);
 // The history never stores the account number.
 assert.equal((await pool.query(`SELECT count(*)::int n FROM "TryoutPrizeClaimHistory" WHERE "claimId"=$1 AND after::text LIKE '%081234567890%'`,[id])).rows[0].n,0);
});

test('failed transfers require a reason, notify, and allow correction only when requested',async()=>{
 const t=await ended({winners:1,tiers:[75000]});const w=await participant(t,900);await publish(t);
 const id=(await pool.query('SELECT id FROM "TryoutPrizeClaim" WHERE "userId"=$1',[w])).rows[0].id;
 await claim(t,w,good);
 const v=()=>pool.query('SELECT version FROM "TryoutPrizeClaim" WHERE id=$1',[id]).then(r=>r.rows[0].version);
 const fail=async(input)=>pool.query('SELECT prize_mark_failed($1,$2,$3::jsonb) c',[id,'admin-1',JSON.stringify(input)]);
 await assert.rejects(fail({version:await v(),reason:''}),/alasan/i);
 const failed=(await fail({version:await v(),reason:'Nomor tidak terdaftar',allowCorrection:false})).rows[0].c;
 assert.equal(failed.status,'TRANSFER_FAILED');assert.equal(failed.correctionRequested,false);
 await assert.rejects(claim(t,w,{...good,accountNumber:'081111111111'}),/belum diminta oleh admin/);
 const requested=(await pool.query('SELECT prize_request_correction($1,$2,$3::jsonb) c',[id,'admin-1',JSON.stringify({version:await v()})])).rows[0].c;
 assert.equal(requested.correctionRequested,true);
 const fixed=(await claim(t,w,{...good,accountNumber:'081111111111',provider:'OVO'})).rows[0].c;
 assert.equal(fixed.status,'PENDING_TRANSFER');assert.equal(fixed.provider,'OVO');
 const types=(await pool.query(`SELECT type FROM "UserNotification" WHERE "userId"=$1 AND type LIKE 'PRIZE_%' ORDER BY type`,[w])).rows.map(r=>r.type);
 assert.ok(types.includes('PRIZE_TRANSFER_FAILED'));
 const n=(await pool.query(`SELECT title,message FROM "UserNotification" WHERE "userId"=$1 AND type='PRIZE_TRANSFER_FAILED' LIMIT 1`,[w])).rows[0];
 assert.equal(n.title,'Transfer Hadiah Bermasalah');assert.equal(n.message,'Terdapat kendala dalam transfer hadiahmu. Silakan periksa detail klaim hadiah.');
});

test('overdue transfers are detected and analytics expose lifecycle metrics',async()=>{
 const t=await ended({winners:1,tiers:[10000]});const w=await participant(t,900);await publish(t);await claim(t,w,good);
 await pool.query(`UPDATE "TryoutPrizeClaim" SET "transferDeadline"=NOW()-interval '1 day' WHERE "userId"=$1`,[w]);
 const analytics=(await pool.query('SELECT lifecycle_analytics($1) a',[t])).rows[0].a;
 assert.equal(analytics.prizes.overdue,1);assert.equal(analytics.prizes.winners,1);assert.equal(analytics.prizes.claimed,1);
 assert.equal(analytics.registrationsByMethod.FREE,1);assert.equal(analytics.participation.finished,1);
 assert.equal((await pool.query('SELECT prize_claim_state($1,$2) c',[t,w])).rows[0].c.overdue,true);
});

test('functions and tables are not callable by public database roles',async()=>{
 const rows=(await pool.query(`SELECT count(*)::int n FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND (p.proname LIKE 'lifecycle\\_%' OR p.proname LIKE 'prize\\_%')
  AND has_function_privilege('public',p.oid,'EXECUTE')`)).rows[0].n;
 assert.equal(rows,0);
});
