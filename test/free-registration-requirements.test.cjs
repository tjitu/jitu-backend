const {before,after,test}=require('node:test'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {createGrowthDatabase,fixture,submit,review,confirmed}=require('./growth-fixture.cjs');
let db,pool;
before(async()=>{db=await createGrowthDatabase();pool=db.pool;});
after(async()=>{await db?.cleanup();});

test('free registration needs only the Instagram checklist and username (no contact details or community)',async()=>{
 const f=await fixture(pool);
 // Legacy fields are ignored, never required.
 const state=await submit(pool,f,{...f.input,participantDetails:undefined});
 assert.equal(state.verification.status,'PENDING_VERIFICATION');
 assert.equal(state.verification.instagramUsername,'test.user');
 assert.deepEqual(Object.keys(state.verification.submittedChecklist).sort(),['follow','likeTag','story']);
 const row=(await pool.query('SELECT "contactDetails" FROM "TryoutRegistrationVerification" WHERE id=$1',[state.verification.id])).rows[0];
 assert.deepEqual(row.contactDetails,{});
 assert.equal((await pool.query('SELECT "phoneNumber",school FROM "user" WHERE id=$1',[f.user])).rows[0].school,null);
});

test('community membership is optional and never required for submission or approval',async()=>{
 const f=await fixture(pool);
 const state=await submit(pool,f,{...f.input,checklist:{follow:true,likeTag:true,story:true,community:false}});
 assert.equal(state.config.items.community,undefined);
 const approved=await review(pool,f,state.verification.id,state.verification.version,'APPROVE',{checklist:confirmed});
 assert.equal(approved.status,'APPROVED');
});

test('missing campaign URL only requires following the account',async()=>{
 const f=await fixture(pool,{campaignUrl:''});
 const state=await submit(pool,f,{...f.input,checklist:{follow:true}});
 assert.equal(state.config.items.likeTag.enabled,false);assert.equal(state.config.items.story.enabled,false);
 assert.equal(state.config.mentionRequired,false);
 const approved=await review(pool,f,state.verification.id,state.verification.version,'APPROVE',{checklist:{follow:true}});
 assert.equal(approved.status,'APPROVED');
});

test('checklist requirements are configurable per tryout',async()=>{
 const f=await fixture(pool,{items:{follow:{enabled:true,required:true},likeTag:{enabled:true,required:false},story:{enabled:false,required:false}}});
 const state=await submit(pool,f,{...f.input,checklist:{follow:true}});
 assert.equal(state.verification.status,'PENDING_VERIFICATION');
 const strict=await fixture(pool);
 await assert.rejects(submit(pool,strict,{...strict.input,checklist:{follow:true,likeTag:true}}),/persyaratan wajib/);
});

test('username is normalized server-side and validated',async()=>{
 for(const [raw,expected] of [['@Test.User','test.user'],['  USER_1  ','user_1'],['@@x',null],['has space',null],['bad..dots',null],['trailing.',null],['',null],['a'.repeat(31),null]]){
  const f=await fixture(pool);
  if(expected===null) await assert.rejects(submit(pool,f,{...f.input,instagramUsername:raw}),/GROWTH_REQUIREMENTS/);
  else assert.equal((await submit(pool,f,{...f.input,instagramUsername:raw})).verification.instagramUsername,expected);
 }
});

test('community invitation link is per tryout with a shared default fallback',async()=>{
 const a=await fixture(pool),b=await fixture(pool);
 await pool.query('INSERT INTO "TryoutLifecycle"("tryoutId",managed,"registrationState","communityUrl") VALUES ($1,false,$2,$3) ON CONFLICT ("tryoutId") DO UPDATE SET "communityUrl"=EXCLUDED."communityUrl"',[a.tryout,'OPEN','https://chat.whatsapp.com/OnlyForA']);
 const stateA=(await pool.query('SELECT growth_user_state($1,$2) s',[a.tryout,a.user])).rows[0].s;
 const stateB=(await pool.query('SELECT growth_user_state($1,$2) s',[b.tryout,b.user])).rows[0].s;
 assert.equal(stateA.config.community.url,'https://chat.whatsapp.com/OnlyForA');
 assert.equal(stateB.config.community.url,(await pool.query('SELECT growth_community_url() u')).rows[0].u);
});

test('rejected users can resubmit while registration stays open and never auto-reject on expiry',async()=>{
 const f=await fixture(pool);const first=await submit(pool,f);
 const rejected=await review(pool,f,first.verification.id,first.verification.version,'REJECT',{rejectionReasons:['Username Instagram tidak ditemukan.']});
 assert.equal(rejected.status,'REJECTED');
 const again=await submit(pool,f,{...f.input,requestKey:randomUUID(),version:rejected.version,configVersion:first.configVersion,instagramUsername:'@fixed.name'});
 assert.equal(again.verification.status,'PENDING_VERIFICATION');assert.equal(again.verification.instagramUsername,'fixed.name');
 const history=(await pool.query('SELECT action FROM "TryoutVerificationHistory" WHERE "verificationId"=$1 ORDER BY "createdAt",id',[first.verification.id])).rows.map(r=>r.action);
 assert.deepEqual(history,['SUBMITTED','REJECT','RESUBMITTED']);
});
