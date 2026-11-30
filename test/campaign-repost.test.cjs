const {before,after,test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs/promises'),path=require('node:path');
const {createGrowthDatabase,fixture,submit,review}=require('./growth-fixture.cjs');
let db,pool,pending,approved,pendingBefore,approvedBefore;
const oldChecks={follow:true,like:true,tag:true,story:true,mention:true};
const oldInput=f=>({...f.input,checklist:{follow:true,likeTag:true,story:true}});
const state=async f=>(await pool.query('SELECT growth_user_state($1,$2) s',[f.tryout,f.user])).rows[0].s;
before(async()=>{
 db=await createGrowthDatabase({through:'20261130000100_leaderboard_highlight'});pool=db.pool;
 pending=await fixture(pool);let v=(await submit(pool,pending,oldInput(pending))).verification;
 await review(pool,pending,v.id,v.version,'SAVE_PROGRESS',{checklist:oldChecks});
 pendingBefore=(await pool.query('SELECT * FROM "TryoutRegistrationVerification" WHERE "userId"=$1',[pending.user])).rows[0];
 approved=await fixture(pool);v=(await submit(pool,approved,oldInput(approved))).verification;
 await review(pool,approved,v.id,v.version,'APPROVE',{checklist:oldChecks});
 approvedBefore=(await pool.query('SELECT * FROM "TryoutRegistrationVerification" WHERE "userId"=$1',[approved.user])).rows[0];
 await pool.query('BEGIN');
 try{for(const name of ['20261130000200_campaign_repost_config','20261130000300_campaign_repost_rules','20261130000400_campaign_repost_transition']){
  await pool.query(await fs.readFile(path.resolve('prisma/migrations',name,'migration.sql'),'utf8'));
 }await pool.query('COMMIT');}catch(error){await pool.query('ROLLBACK');throw error;}
});
after(async()=>{await db?.cleanup();});

test('default and legacy configurations require repost without Story or mention',async()=>{
 const defaults=(await pool.query('SELECT growth_defaults() c')).rows[0].c;
 assert.deepEqual(defaults.items.repost,{enabled:true,required:true});assert.equal(defaults.items.story.enabled,false);assert.equal(defaults.mentionRequired,false);
 const current=await state(pending);assert.equal(current.config.items.repost.required,true);assert.equal(current.config.items.story.enabled,false);assert.equal(current.config.mentionRequired,false);
 const disabled=(await pool.query(`SELECT growth_validate_config('{"items":{"story":{"enabled":false,"required":false}},"mentionRequired":true}') c`)).rows[0].c;
 assert.equal(disabled.items.repost.enabled,false);assert.equal(disabled.mentionRequired,false);
});
test('pending Story confirmations are not reused as repost evidence and the transition is audited',async()=>{
 const current=await state(pending),v=current.verification;
 assert.equal(v.status,'PENDING_VERIFICATION');assert.equal(v.version,pendingBefore.version+1);
 assert.equal(v.submittedChecklist.repost,false);assert.equal('story' in v.submittedChecklist,false);
 const stored=(await pool.query('SELECT "adminChecklist" FROM "TryoutRegistrationVerification" WHERE id=$1',[v.id])).rows[0].adminChecklist;
 assert.equal(stored.like,true);assert.equal(stored.story,undefined);assert.equal(stored.mention,undefined);assert.equal(stored.repost,undefined);
 await assert.rejects(review(pool,pending,v.id,pendingBefore.version,'APPROVE',{checklist:oldChecks}),/GROWTH_CONFLICT/);
 await assert.rejects(review(pool,pending,v.id,v.version,'APPROVE',{checklist:oldChecks}),/Konfirmasi seluruh/);
 const history=(await pool.query(`SELECT before,after FROM "TryoutVerificationHistory" WHERE "verificationId"=$1 AND action='REQUIREMENTS_UPDATED'`,[v.id])).rows;
 assert.equal(history.length,1);assert.equal(history[0].before.adminChecklist.story,true);assert.equal(history[0].after.submittedChecklist.repost,false);
 const result=await review(pool,pending,v.id,v.version,'APPROVE',{checklist:{repost:true}});assert.equal(result.status,'APPROVED');
});
test('approved registrations and historical snapshots retain their original evidence and exam access',async()=>{
 const current=(await pool.query('SELECT * FROM "TryoutRegistrationVerification" WHERE "userId"=$1',[approved.user])).rows[0];
 assert.equal(current.status,'APPROVED');assert.equal(current.version,approvedBefore.version);assert.deepEqual(current.configSnapshot,approvedBefore.configSnapshot);assert.deepEqual(current.adminChecklist,approvedBefore.adminChecklist);
 assert.equal((await state(approved)).isRegistered,true);
});
test('new submissions require an explicit repost claim; old Story claims cannot bypass it',async()=>{
 const f=await fixture(pool);
 await assert.rejects(submit(pool,f,{...f.input,checklist:{follow:true,likeTag:true,story:true,mention:true}}),/Lengkapi seluruh/);
 const s=await submit(pool,f);assert.equal(s.verification.status,'PENDING_VERIFICATION');assert.equal(s.verification.submittedChecklist.repost,true);
 assert.deepEqual(Object.keys(s.verification.submittedChecklist).sort(),['follow','likeTag','repost']);
});
test('like and repost are verified independently when tag requirements are disabled',async()=>{
 const f=await fixture(pool,{items:{follow:{enabled:true,required:true},likeTag:{enabled:false,required:false},repost:{enabled:true,required:true}}});
 const v=(await submit(pool,f,{...f.input,checklist:{follow:true,repost:true}})).verification;
 await assert.rejects(review(pool,f,v.id,v.version,'APPROVE',{checklist:{follow:true,repost:true}}),/Konfirmasi seluruh/);
 const result=await review(pool,f,v.id,v.version,'APPROVE',{checklist:{follow:true,like:true,repost:true}});
 assert.equal(result.status,'APPROVED');assert.equal(result.adminChecklist.mention,undefined);
});
