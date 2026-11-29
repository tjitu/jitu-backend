const {test}=require('node:test');
const assert=require('node:assert/strict');
const {invNorm,pearson,calibrateItems,buildSql,summarize}=require('../scripts/irt-calibration.cjs');

// Deterministic PRNG so the test never flakes.
function rng(seed){let s=seed>>>0;return()=>{s=(s*1664525+1013904223)>>>0;return s/4294967296;};}
function normal(r){let u=0,v=0;while(u===0)u=r();while(v===0)v=r();return Math.sqrt(-2*Math.log(u))*Math.cos(2*Math.PI*v);}
const D=1.702;

function simulate({people,items,seed=7}){
 const r=rng(seed);
 const truth=Array.from({length:items},(_,i)=>({id:'q'+i,subtestId:'s1',type:'PILIHAN_GANDA',a:0.6+r()*1.0,b:-1.5+3*(i/(items-1)),c:0.2}));
 const participants=[];
 for(let p=0;p<people;p++){
  const theta=normal(r),row={};
  for(const t of truth){const prob=t.c+(1-t.c)/(1+Math.exp(-D*t.a*(theta-t.b)));row[t.id]=r()<prob?1:0;}
  participants.push(row);
 }
 return {truth,participants};
}
const label=(b)=>b<-0.5?'EASY':b>0.5?'HARD':'MEDIUM';

test('inverse normal CDF and correlation helpers are accurate',()=>{
 assert.ok(Math.abs(invNorm(0.5))<1e-9);
 assert.ok(Math.abs(invNorm(0.975)-1.959964)<1e-5);
 assert.ok(Math.abs(invNorm(0.1)+1.281552)<1e-5);
 assert.ok(Math.abs(pearson([1,2,3,4],[2,4,6,8])-1)<1e-12);
 assert.equal(pearson([1,1,1],[1,2,3]),0);
});

test('calibration recovers item difficulty and discrimination ordering from a large simulated sample',()=>{
 const {truth,participants}=simulate({people:1500,items:40});
 const items=truth.map(t=>({id:t.id,subtestId:t.subtestId,type:t.type,difficulty:'MEDIUM'})); // uninformative prior
 const est=calibrateItems(items,participants,{priorWeight:10,minN:30});
 const corr=(key)=>pearson(est.map(e=>e[key]),truth.map(t=>t[key]));
 assert.ok(corr('b')>0.93,'difficulty recovery '+corr('b'));
 assert.ok(corr('a')>0.3,'discrimination recovery '+corr('a'));
 assert.ok(est.every(e=>e.source==='EMPIRICAL'));
 for(const e of est){assert.ok(e.a>=0.3&&e.a<=2.5&&e.b>=-3&&e.b<=3&&e.c===0.2);}
 // Easy items must get a lower b than hard items.
 assert.ok(est[0].b<est[39].b);
});

test('with few participants the author difficulty label dominates (blended, never wild)',()=>{
 const {truth,participants}=simulate({people:12,items:30,seed:3});
 const items=truth.map(t=>({id:t.id,subtestId:t.subtestId,type:t.type,difficulty:label(t.b)}));
 const est=calibrateItems(items,participants,{priorWeight:50,minN:30});
 assert.ok(est.every(e=>e.source==='BLENDED'||e.source==='PRIOR')); // all-correct items carry no information
 assert.ok(est.every(e=>e.weight<0.25));
 const easy=est.filter((e,i)=>label(truth[i].b)==='EASY'),hard=est.filter((e,i)=>label(truth[i].b)==='HARD');
 const avg=(xs)=>xs.reduce((s,e)=>s+e.b,0)/xs.length;
 assert.ok(avg(easy)<avg(hard),'EASY labelled items should end up easier than HARD ones');
 assert.ok(est.every(e=>Math.abs(e.b)<=1.6&&Math.abs(e.a-1)<=0.6));
});

test('items nobody (or everybody) answers correctly fall back to the prior instead of producing infinities',()=>{
 const items=[{id:'allright',subtestId:'s',type:'PILIHAN_GANDA',difficulty:'EASY'},{id:'allwrong',subtestId:'s',type:'ISIAN_SINGKAT',difficulty:'HARD'},{id:'mixed',subtestId:'s',type:'PILIHAN_GANDA',difficulty:'MEDIUM'}];
 const participants=Array.from({length:50},(_,i)=>({allright:1,allwrong:0,mixed:i%2}));
 const est=Object.fromEntries(calibrateItems(items,participants).map(e=>[e.id,e]));
 assert.equal(est.allright.source,'PRIOR');assert.equal(est.allright.b,-1);assert.equal(est.allright.a,1);
 assert.equal(est.allwrong.source,'PRIOR');assert.equal(est.allwrong.b,1);assert.equal(est.allwrong.c,0);
 for(const e of Object.values(est)){assert.ok(Number.isFinite(e.a)&&Number.isFinite(e.b));}
});

test('generated SQL contains only validated ids and numbers, keeps a backup, and is one transaction',()=>{
 const rows=[{id:'abc-123',a:1.2,b:-0.4,c:0.2},{id:'x_9',a:0.8,b:1.1,c:0}];
 const sql=buildSql(rows,{batch:'calib-20261129'});
 assert.match(sql,/^-- IRT item calibration/);assert.ok(sql.includes('BEGIN;')&&sql.includes('COMMIT;'));
 assert.ok(sql.includes('"QuestionIrtBackup"')&&sql.includes("('abc-123',1.2,-0.4,0.2)"));
 assert.ok(sql.includes('Rollback:'));
 assert.throws(()=>buildSql([{id:"x'; DROP TABLE \"Question\";--",a:1,b:0,c:0}],{batch:'b'}),/Unsafe question id/);
 assert.throws(()=>buildSql([{id:'ok',a:NaN,b:0,c:0}],{batch:'b'}),/Invalid a/);
 assert.throws(()=>buildSql(rows,{batch:"b'; --"}),/Unsafe batch/);
});

test('summary statistics describe a score distribution',()=>{
 const s=summarize([300,400,500,600,700]);
 assert.deepEqual([s.n,s.min,s.median,s.max,s.mean],[5,300,500,700,500]);
});

test('participants with no correct answer are ignored when estimating items (but not when disabled)',()=>{
 const items=[{id:'q1',subtestId:'s',type:'PILIHAN_GANDA',difficulty:'MEDIUM'},{id:'q2',subtestId:'s',type:'PILIHAN_GANDA',difficulty:'MEDIUM'}];
 const real=Array.from({length:40},(_,i)=>({q1:i%4===0?0:1,q2:(i+1)%2}));
 const empty=Array.from({length:40},()=>({q1:0,q2:0}));
 const withEmpty=calibrateItems(items,[...real,...empty],{excludeEmpty:false}).find(e=>e.id==='q1');
 const without=calibrateItems(items,[...real,...empty]).find(e=>e.id==='q1');
 assert.equal(without.n,40);assert.equal(withEmpty.n,80);
 assert.ok(without.b<withEmpty.b,'empty attempts must not make items look harder');
});

const {standardizeSubtests,mean:meanOf,sd:sdOf}=require('../scripts/irt-calibration.cjs');
function cohort(n,{seed=5,shift=0.8,spread=0.5,empty=0}={}){
 const r=rng(seed);const rows=[];
 for(let i=0;i<n;i++){rows.push({attemptId:'a'+i,active:true,subtests:[{subtestId:'PU',theta:shift+spread*normal(r)},{subtestId:'PM',theta:-0.4+0.9*normal(r)}]});}
 for(let i=0;i<empty;i++)rows.push({attemptId:'e'+i,active:false,subtests:[{subtestId:'PU',theta:-2.1},{subtestId:'PM',theta:-2.1}]});
 return rows;
}

test('standardization puts every subtest at mean 500 and SD 100 regardless of how compressed the raw theta is',()=>{
 const {scored,scale}=standardizeSubtests(cohort(300));
 assert.deepEqual([scale.mean,scale.sd,scale.min,scale.max],[500,100,200,1000]);
 for(const id of ['PU','PM']){
  const scores=scored.map(s=>s.subtests.find(x=>x.subtestId===id).score);
  assert.ok(Math.abs(meanOf(scores)-500)<1.5,id+' mean '+meanOf(scores));
  assert.ok(Math.abs(sdOf(scores)-100)<2,id+' sd '+sdOf(scores));
 }
 // The best participants can now reach 700+ (the old scale topped out around 700 for a perfect paper).
 assert.ok(Math.max(...scored.map(s=>s.overall))>650);
 // Overall score is the rounded mean of the subtest scores and stays inside the bounds.
 for(const s of scored){assert.equal(s.overall,Math.round(meanOf(s.subtests.map(x=>x.score))));assert.ok(s.overall>=200&&s.overall<=1000);}
});

test('standardization is monotone in theta and clamps to 200..1000',()=>{
 const rows=cohort(200);
 rows.push({attemptId:'top',active:true,subtests:[{subtestId:'PU',theta:50},{subtestId:'PM',theta:50}]});
 rows.push({attemptId:'bottom',active:true,subtests:[{subtestId:'PU',theta:-50},{subtestId:'PM',theta:-50}]});
 const {scored}=standardizeSubtests(rows);
 const by=Object.fromEntries(scored.map(s=>[s.attemptId,s]));
 assert.equal(by.top.overall,1000);assert.equal(by.bottom.overall,200);
 const ordered=[...rows].sort((a,b)=>a.subtests[0].theta-b.subtests[0].theta).map(r=>by[r.attemptId].subtests[0].score);
 for(let i=1;i<ordered.length;i++)assert.ok(ordered[i]>=ordered[i-1]);
});

test('abandoned attempts do not distort the cohort scale but are still scored',()=>{
 const withEmpty=cohort(120,{empty:30});
 const {scored,stats}=standardizeSubtests(withEmpty);
 assert.equal(stats.get('PU').n,120);
 const active=scored.filter(s=>s.attemptId.startsWith('a'));
 assert.ok(Math.abs(meanOf(active.map(s=>s.subtests[0].score))-500)<2);
 assert.ok(scored.filter(s=>s.attemptId.startsWith('e')).every(s=>s.overall<350));
});

test('standardization refuses a cohort that is too small or has no variance',()=>{
 assert.throws(()=>standardizeSubtests(cohort(5)),/at least 10 participants/);
 const flat=Array.from({length:30},(_,i)=>({attemptId:'f'+i,active:true,subtests:[{subtestId:'PU',theta:0.3}]}));
 assert.throws(()=>standardizeSubtests(flat),/non-constant/);
});
