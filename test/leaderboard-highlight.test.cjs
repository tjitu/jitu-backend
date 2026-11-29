const {before,after,test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs/promises'),path=require('node:path');
const {createGrowthDatabase,fixture}=require('./growth-fixture.cjs');
let db,pool,legacy;
before(async()=>{
 db=await createGrowthDatabase();pool=db.pool;legacy=await fixture(pool);
 await pool.query('UPDATE "TryoutLifecycle" SET "prizeWinnerCount"=5 WHERE "tryoutId"=$1',[legacy.tryout]);
 // Recreate the pre-upgrade column state to exercise the real backfill SQL on existing tryouts.
 await pool.query('ALTER TABLE "TryoutLifecycle" DROP COLUMN "leaderboardHighlightCount"');
 await pool.query(await fs.readFile(path.resolve('prisma/migrations/20261130000100_leaderboard_highlight/migration.sql'),'utf8'));
});
after(async()=>{await db?.cleanup();});
const state=async id=>(await pool.query('SELECT lifecycle_state($1) s',[id])).rows[0].s;
const update=async(id,input)=>(await pool.query('SELECT lifecycle_update($1,$2,$3::jsonb) s',[id,'team-admin',JSON.stringify(input)])).rows[0].s;

test('existing five-winner tryouts retain five highlights and new tryouts default to ten without prizes',async()=>{
 assert.equal((await state(legacy.tryout)).leaderboardHighlightCount,5);
 const f=await fixture(pool);const s=await state(f.tryout);assert.equal(s.leaderboardHighlightCount,10);assert.equal(s.prize.enabled,false);
});
test('each tryout independently saves 5, 10 or 0 highlights without enabling or changing prizes',async()=>{
 const a=await fixture(pool),b=await fixture(pool);let s=await state(a.tryout);
 s=await update(a.tryout,{version:s.version,leaderboardHighlightCount:5});
 assert.equal(s.leaderboardHighlightCount,5);assert.equal(s.prize.enabled,false);assert.equal(s.prize.winnerCount,10);
 assert.equal((await state(b.tryout)).leaderboardHighlightCount,10);
 s=await update(a.tryout,{version:s.version,leaderboardHighlightCount:0});assert.equal(s.leaderboardHighlightCount,0);
 s=await update(a.tryout,{version:s.version,leaderboardHighlightCount:10});assert.equal(s.leaderboardHighlightCount,10);
 const audit=(await pool.query('SELECT "actorId",after FROM "TryoutLifecycleAudit" WHERE "tryoutId"=$1 ORDER BY "createdAt" DESC',[a.tryout])).rows[0];
 assert.equal(audit.actorId,'team-admin');assert.equal(audit.after.leaderboardHighlightCount,10);
});
test('highlight limits and stale versions are enforced with no partial changes',async()=>{
 const f=await fixture(pool),s=await state(f.tryout);
 for(const value of [-1,101,1.5,'5',null,true])await assert.rejects(update(f.tryout,{version:s.version,leaderboardHighlightCount:value}),/bilangan bulat 0-100/);
 assert.equal((await state(f.tryout)).version,s.version);
 await update(f.tryout,{version:s.version,leaderboardHighlightCount:5});
 await assert.rejects(update(f.tryout,{version:s.version,leaderboardHighlightCount:10}),/GROWTH_CONFLICT/);
 assert.equal((await state(f.tryout)).leaderboardHighlightCount,5);
});
test('presentation highlights remain editable after final publication without altering final ranks or prizes',async()=>{
 const f=await fixture(pool);await pool.query('SELECT lifecycle_row($1)',[f.tryout]);
 await pool.query('UPDATE "TryoutLifecycle" SET "resultsPublishedAt"=NOW() WHERE "tryoutId"=$1',[f.tryout]);
 await pool.query('INSERT INTO "TryoutFinalRanking"("tryoutId","userId",rank,score) VALUES($1,$2,1,800)',[f.tryout,f.user]);
 const before=await state(f.tryout),after=await update(f.tryout,{version:before.version,leaderboardHighlightCount:5});
 assert.equal(after.leaderboardHighlightCount,5);assert.deepEqual(after.prize,before.prize);
 assert.equal((await pool.query('SELECT rank FROM "TryoutFinalRanking" WHERE "tryoutId"=$1',[f.tryout])).rows[0].rank,1);
});
