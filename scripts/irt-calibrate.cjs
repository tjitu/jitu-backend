#!/usr/bin/env node
'use strict';
/**
 * IRT item calibration for JITU tryouts.
 *
 *   DATABASE_URL=postgres://... node scripts/irt-calibrate.cjs --tryout=<id>[,<id>] [options]
 *
 * Default mode is READ-ONLY: it writes a report (JSON + CSV) and a reviewable SQL file to --out (default ./irt-out)
 * and prints how scores would change. Nothing is written to the database unless you pass BOTH --apply and --confirm.
 *
 * Options
 *   --tryout=ID,ID     tryouts to calibrate (required)
 *   --min-n=30         responses needed before an item is labelled EMPIRICAL (otherwise BLENDED with the difficulty prior)
 *   --prior-weight=50  pseudo-observations given to the prior (higher = trust EASY/MEDIUM/HARD labels more)
 *   --out=DIR          output directory
 *   --standardize      score on the UTBK-like cohort scale: per subtest 500 + 100*(theta-mean)/sd, clamped to 200..1000.
 *                      Run it AFTER the exam ended and BEFORE publishing results (the scale is relative to the cohort).
 *   --keep-params      do not touch item parameters; only re-score/standardize with the parameters currently stored
 *   --apply --confirm  update Question.irt_a/b/c in one transaction (old values go to "QuestionIrtBackup")
 *   --rescore          with --apply: recompute scores for tryouts whose results are NOT yet published
 *   IRT_DB_SSL=relaxed accept the pooler certificate without a CA bundle (only for this one-off admin script)
 *   IRT_ENGINE_PATH    path to a compiled irt.engine.js (defaults to ../dist/src/modules/irt/irt.engine.js, run `npm run build` first)
 */
const fs = require('node:fs');
const path = require('node:path');
const { calibrateItems, summarize, buildSql, mean, sd, standardizeSubtests } = require('./irt-calibration.cjs');

function parseArgs(argv) {
  const out = { flags: new Set() };
  for (const arg of argv) {
    const match = arg.match(/^--([^=]+)(?:=(.*))?$/);
    if (!match) continue;
    if (match[2] === undefined) out.flags.add(match[1]); else out[match[1]] = match[2];
  }
  return out;
}

function loadEngine() {
  const enginePath = process.env.IRT_ENGINE_PATH || path.resolve(__dirname, '../dist/src/modules/irt/irt.engine.js');
  if (!fs.existsSync(enginePath)) throw new Error(`IRT engine not found at ${enginePath}. Run "npm run build" first or set IRT_ENGINE_PATH.`);
  return require(enginePath);
}

function scoreAttempts(engine, attempts, subtestsByAttempt, params) {
  const results = [];
  for (const attempt of attempts) {
    const inputs = [];
    for (const [subtestId, items] of subtestsByAttempt.get(attempt.id) ?? []) {
      inputs.push({ subtestId, subtestName: items.name, items: items.list.map((it) => ({
        questionId: it.id, isCorrect: it.correct, isAnswered: it.answered, params: { questionId: it.id, ...params(it) } })) });
    }
    if (inputs.length) results.push({ attempt, evaluation: engine.evaluateTryoutIrt(inputs) });
  }
  return results;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const tryoutIds = String(args.tryout || '').split(',').map((s) => s.trim()).filter(Boolean);
  if (!tryoutIds.length) throw new Error('Pass --tryout=<id>[,<id>]');
  if (!process.env.DATABASE_URL) throw new Error('Set DATABASE_URL (read access is enough unless you use --apply).');
  const apply = args.flags.has('apply') && args.flags.has('confirm');
  if (args.flags.has('apply') && !apply) throw new Error('--apply needs --confirm as well.');
  const minN = Number(args['min-n'] ?? 30), priorWeight = Number(args['prior-weight'] ?? 50);
  const standardize = args.flags.has('standardize'), keepParams = args.flags.has('keep-params');
  const engine = loadEngine();
  const { Client } = require('pg');
  const client = new Client({ connectionString: process.env.DATABASE_URL, ssl: process.env.IRT_DB_SSL === 'relaxed' ? { rejectUnauthorized: false } : undefined });
  await client.connect();
  try {
    await client.query('SET default_transaction_read_only = on'); // reporting is strictly read-only
    const outDir = path.resolve(args.out || 'irt-out');
    fs.mkdirSync(outDir, { recursive: true });
    const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
    const report = { generatedAt: new Date().toISOString(), options: { minN, priorWeight }, tryouts: [] };
    const allCalibration = [], rescorePlan = [];

    for (const tryoutId of tryoutIds) {
      const { rows: questions } = await client.query(
        `SELECT q.id,q.subtest_id AS "subtestId",q.type::text AS type,q.difficulty,s.name::text AS "subtestName",q.irt_a,q.irt_b,q.irt_c
         FROM "Question" q JOIN "Subtest" s ON s.id=q.subtest_id WHERE s.try_out_id=$1 AND COALESCE(q.status,'DRAFT')='READY'`, [tryoutId]);
      const { rows: attempts } = await client.query(
        `SELECT a.id,a.total_score AS "totalScore" FROM "TryOutAttempt" a JOIN "user" u ON u.id=a."userId"
         WHERE a.try_out_id=$1 AND a.status='FINISHED' AND COALESCE(u."isSandbox",false)=false AND COALESCE(u."isBanned",false)=false`, [tryoutId]);
      const { rows: released } = await client.query('SELECT lifecycle_results_available($1) AS released', [tryoutId]).catch(() => ({ rows: [{ released: null }] }));
      const entry = { tryoutId, questions: questions.length, participants: attempts.length, resultsReleased: released[0].released, warnings: [] };
      if (attempts.length < 2 || !questions.length) { entry.skipped = 'Not enough finished attempts or ready questions.'; report.tryouts.push(entry); continue; }
      const { rows: answers } = await client.query('SELECT tryout_attempt_id AS "attemptId",question_id AS "questionId","isCorrect" FROM "UserAnswer" WHERE tryout_attempt_id = ANY($1)', [attempts.map((a) => a.id)]);
      const correct = new Map();
      for (const row of answers) correct.set(`${row.attemptId}|${row.questionId}`, row.isCorrect === true);
      // Every participant saw every ready question; unanswered counts as incorrect (same rule as the engine).
      const participants = attempts.map((a) => Object.fromEntries(questions.map((q) => [q.id, correct.get(`${a.id}|${q.id}`) ? 1 : 0])));
      const calibration = calibrateItems(questions.map((q) => ({ id: q.id, subtestId: q.subtestId, type: q.type, difficulty: q.difficulty, c: q.irt_c })), participants, { minN, priorWeight });
      const calById = new Map((keepParams ? questions.map((q) => ({ id: q.id, a: q.irt_a, b: q.irt_b, c: q.irt_c, source: 'STORED' })) : calibration).map((r) => [r.id, r]));
      // Score distributions under current parameters vs the new ones.
      const subtestsByAttempt = new Map();
      for (const attempt of attempts) {
        const map = new Map();
        for (const q of questions) {
          if (!map.has(q.subtestId)) map.set(q.subtestId, { name: q.subtestName, list: [] });
          map.get(q.subtestId).list.push({ id: q.id, correct: correct.get(`${attempt.id}|${q.id}`) === true, answered: correct.has(`${attempt.id}|${q.id}`) });
        }
        subtestsByAttempt.set(attempt.id, map);
      }
      const qById = new Map(questions.map((q) => [q.id, q]));
      const current = scoreAttempts(engine, attempts, subtestsByAttempt, (it) => ({ a: qById.get(it.id).irt_a, b: qById.get(it.id).irt_b, c: qById.get(it.id).irt_c }));
      const proposed = scoreAttempts(engine, attempts, subtestsByAttempt, (it) => ({ a: calById.get(it.id).a, b: calById.get(it.id).b, c: calById.get(it.id).c }));
      if (standardize) {
        // Participants with no correct answer are excluded from the cohort statistics only.
        const active = new Set(attempts.filter((a) => (subtestsByAttempt.get(a.id) ? [...subtestsByAttempt.get(a.id).values()].some((g) => g.list.some((it) => it.correct)) : false)).map((a) => a.id));
        const std = standardizeSubtests(proposed.map((r) => ({ attemptId: r.attempt.id, active: active.has(r.attempt.id),
          subtests: r.evaluation.subtestScores.map((s) => ({ subtestId: s.subtestId, theta: s.theta })) })), { minN: 10 });
        const byAttempt = new Map(std.scored.map((x) => [x.attemptId, x]));
        for (const r of proposed) {
          const scored = byAttempt.get(r.attempt.id);
          const scoreBySubtest = new Map(scored.subtests.map((x) => [x.subtestId, x.score]));
          r.evaluation.subtestScores = r.evaluation.subtestScores.map((s) => ({ ...s, score: scoreBySubtest.get(s.subtestId) }));
          r.evaluation.overallScore = scored.overall;
        }
        entry.scale = { ...std.scale, cohort: active.size, perSubtest: Object.fromEntries([...std.stats].map(([id, v]) => [id, { n: v.n, thetaMean: Number(v.thetaMean.toFixed(3)), thetaSd: Number(v.thetaSd.toFixed(3)) }])) };
        if (active.size < 100) entry.warnings.push(`Standardizing on only ${active.size} participants: the scale is unstable. Re-run when the whole cohort has finished.`);
      }
      const thetas = proposed.flatMap((r) => r.evaluation.subtestScores.map((s) => s.theta));
      const mu = mean(thetas), sigma = sd(thetas) || 1;
      const zScaled = proposed.map((r) => Math.round(Math.max(200, Math.min(1000, mean(r.evaluation.subtestScores.map((s) => Math.max(200, Math.min(1000, 500 + 100 * (s.theta - mu) / sigma))))))));
      entry.sources = keepParams ? { STORED: questions.length } : calibration.reduce((acc, r) => ((acc[r.source] = (acc[r.source] || 0) + 1), acc), {});
      entry.scores = {
        stored: summarize(attempts.map((a) => Number(a.totalScore))),
        recomputedCurrentParams: summarize(current.map((r) => r.evaluation.overallScore)),
        proposedParams: summarize(proposed.map((r) => r.evaluation.overallScore)),
        proposedParamsStandardized: summarize(zScaled),
      };
      entry.thetaPopulation = { mean: Number(mu.toFixed(3)), sd: Number(sigma.toFixed(3)) };
      if (attempts.length < 100) entry.warnings.push(`Only ${attempts.length} participants: parameters are rough estimates. Prefer re-running with at least 100.`);
      if (released[0].released) entry.warnings.push('Results are already published: report only. Parameters and scores of this tryout are NOT changed.');
      report.tryouts.push(entry);
      // Released tryouts are report-only: changing their item parameters would no longer match the frozen published scores.
      if (!released[0].released) { if (!keepParams) allCalibration.push(...calibration); rescorePlan.push({ tryoutId, proposed }); }
    }

    const batch = `calib-${stamp}`;
    fs.writeFileSync(path.join(outDir, `irt-report-${stamp}.json`), JSON.stringify(report, null, 2));
    fs.writeFileSync(path.join(outDir, `irt-items-${stamp}.csv`), ['id,subtestId,type,difficulty,n,p,rpb,weight,a,b,c,source',
      ...allCalibration.map((r) => [r.id, r.subtestId, r.type, r.difficulty, r.n, r.p, r.rpb ?? '', r.weight, r.a, r.b, r.c, r.source].join(','))].join('\n'));
    const sql = buildSql(allCalibration, { batch, rescoreTryouts: rescorePlan.map((p) => p.tryoutId) });
    fs.writeFileSync(path.join(outDir, `irt-apply-${stamp}.sql`), sql);
    console.log(JSON.stringify(report, null, 2));
    console.log(`\nFiles written to ${outDir}: irt-report-${stamp}.json, irt-items-${stamp}.csv, irt-apply-${stamp}.sql`);

    if (!apply) { console.log('Read-only run: nothing was changed. Review the files, then re-run with --apply --confirm [--rescore].'); return; }
    await client.query('SET default_transaction_read_only = off');
    await client.query('BEGIN');
    try {
      if (allCalibration.length) await client.query(sql.replace(/^BEGIN;|COMMIT;$/gm, ''));
      if (args.flags.has('rescore')) {
        for (const plan of rescorePlan) {
          for (const { attempt, evaluation } of plan.proposed) {
            for (const s of evaluation.subtestScores) {
              await client.query('UPDATE "TryOutSubtestScore" SET score=$3,theta=$4,sem=$5 WHERE tryout_attempt_id=$1 AND subtest_id=$2', [attempt.id, s.subtestId, s.score, s.theta, s.sem]);
            }
            await client.query('UPDATE "TryOutAttempt" SET total_score=$2 WHERE id=$1', [attempt.id, evaluation.overallScore]);
          }
        }
      }
      await client.query('COMMIT');
      console.log(`Applied ${allCalibration.length} item parameters (batch ${batch})${args.flags.has('rescore') ? ' and re-scored unpublished tryouts' : ''}.`);
    } catch (error) { await client.query('ROLLBACK'); throw error; }
  } finally { await client.end(); }
}

if (require.main === module) main().catch((error) => { console.error(error.message); process.exit(1); });
