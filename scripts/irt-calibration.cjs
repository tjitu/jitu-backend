'use strict';
/**
 * Pure item-calibration math for the JITU IRT engine (no database access).
 *
 * Model: normal-ogive metric used by the engine, P(θ) = c + (1-c)·Φ-like logistic with D=1.702.
 * Method: classical (Lord & Novick) approximation from item-rest biserial correlations, blended with a prior
 * derived from the author's difficulty label so small samples stay sane:
 *   a_emp = ρ / sqrt(1-ρ²)            ρ = biserial item-rest correlation
 *   b_emp = -Φ⁻¹(p_adj) / ρ           p_adj = (p - c) / (1 - c)   (guessing-corrected proportion correct)
 *   a = w·a_emp + (1-w)·1.0,  b = w·b_emp + (1-w)·b_prior,   w = n / (n + priorWeight)
 * Guessing (c) is not estimated: it stays at the value stored on each question (engine default 0.2 / 0 only when missing).
 */

const DIFFICULTY_PRIOR_B = { EASY: -1, MEDIUM: 0, HARD: 1 };
const DEFAULT_C = { PILIHAN_GANDA: 0.2, ISIAN_SINGKAT: 0 };
const BOUNDS = { aMin: 0.3, aMax: 2.5, bMin: -3, bMax: 3 };

const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

/** Inverse standard normal CDF (Acklam's rational approximation, |error| < 1.2e-9). */
function invNorm(p) {
  if (p <= 0) return -Infinity;
  if (p >= 1) return Infinity;
  const a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00];
  const b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01];
  const c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00];
  const d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00];
  const low = 0.02425;
  if (p < low) {
    const q = Math.sqrt(-2 * Math.log(p));
    return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
  }
  if (p > 1 - low) {
    const q = Math.sqrt(-2 * Math.log(1 - p));
    return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
  }
  const q = p - 0.5, r = q * q;
  return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
}
const normPdf = (z) => Math.exp(-0.5 * z * z) / Math.sqrt(2 * Math.PI);

function pearson(x, y) {
  const n = x.length;
  if (n < 2) return 0;
  let sx = 0, sy = 0;
  for (let i = 0; i < n; i++) { sx += x[i]; sy += y[i]; }
  const mx = sx / n, my = sy / n;
  let cov = 0, vx = 0, vy = 0;
  for (let i = 0; i < n; i++) { const dx = x[i] - mx, dy = y[i] - my; cov += dx * dy; vx += dx * dx; vy += dy * dy; }
  return vx > 0 && vy > 0 ? cov / Math.sqrt(vx * vy) : 0;
}

/**
 * @param {Array<{id:string, subtestId:string, type?:string, difficulty?:string, c?:number}>} items
 * @param {Array<Map<string,number>|Record<string,number>>} participants  per participant: questionId -> 1 (correct) | 0
 *        Unanswered or wrong = 0, missing key = the item was not shown to this participant (skipped).
 * @param {{priorWeight?:number, minN?:number, excludeEmpty?:boolean}} options
 */
function calibrateItems(items, participants, options = {}) {
  const priorWeight = options.priorWeight ?? 50;
  const minN = options.minN ?? 30;
  const get = (row, id) => (row instanceof Map ? row.get(id) : row[id]);
  // Participants without a single correct answer (abandoned or auto-finished attempts) say nothing about item
  // difficulty and would push every item harder, so they are left out of the estimation (they are still re-scored).
  if (options.excludeEmpty !== false) {
    participants = participants.filter((row) => items.some((item) => get(row, item.id) === 1));
  }
  const bySubtest = new Map();
  for (const item of items) {
    if (!bySubtest.has(item.subtestId)) bySubtest.set(item.subtestId, []);
    bySubtest.get(item.subtestId).push(item);
  }
  const results = [];
  for (const group of bySubtest.values()) {
    // Rest score per participant within the subtest (excludes the item being calibrated).
    const totals = participants.map((row) => group.reduce((sum, item) => sum + (get(row, item.id) === 1 ? 1 : 0), 0));
    for (const item of group) {
      // Use the guessing parameter stored on the question (that is what scoring uses); fall back to the engine defaults.
      const c = Number.isFinite(item.c) ? item.c : (DEFAULT_C[item.type] ?? 0);
      const priorB = DIFFICULTY_PRIOR_B[String(item.difficulty || '').toUpperCase()] ?? 0;
      const x = [], rest = [];
      participants.forEach((row, index) => {
        const value = get(row, item.id);
        if (value === undefined) return;
        x.push(value === 1 ? 1 : 0);
        rest.push(totals[index] - (value === 1 ? 1 : 0));
      });
      const n = x.length;
      const p = n ? x.reduce((s, v) => s + v, 0) / n : 0;
      let a = 1, b = priorB, source = 'PRIOR', rpb = null, weight = 0;
      const informative = n >= 2 && p > 0.02 && p < 0.98;
      if (informative) {
        rpb = pearson(x, rest);
        const z = invNorm(clamp(p, 0.001, 0.999));
        const biserial = clamp(rpb * Math.sqrt(p * (1 - p)) / normPdf(z), 0.05, 0.9);
        const pAdj = clamp((p - c) / (1 - c), 0.02, 0.98);
        const aEmp = clamp(biserial / Math.sqrt(1 - biserial * biserial), BOUNDS.aMin, BOUNDS.aMax);
        const bEmp = clamp(-invNorm(pAdj) / biserial, BOUNDS.bMin, BOUNDS.bMax);
        weight = n / (n + priorWeight);
        a = weight * aEmp + (1 - weight) * 1;
        b = weight * bEmp + (1 - weight) * priorB;
        source = n >= minN ? 'EMPIRICAL' : 'BLENDED';
      }
      results.push({
        id: item.id, subtestId: item.subtestId, type: item.type ?? null, difficulty: item.difficulty ?? null,
        n, p: Number(p.toFixed(4)), rpb: rpb === null ? null : Number(rpb.toFixed(4)), weight: Number(weight.toFixed(3)),
        a: Number(clamp(a, BOUNDS.aMin, BOUNDS.aMax).toFixed(3)), b: Number(clamp(b, BOUNDS.bMin, BOUNDS.bMax).toFixed(3)), c, source,
      });
    }
  }
  return results;
}

function mean(values) { return values.length ? values.reduce((s, v) => s + v, 0) / values.length : 0; }
function sd(values) {
  if (values.length < 2) return 0;
  const m = mean(values);
  return Math.sqrt(values.reduce((s, v) => s + (v - m) * (v - m), 0) / (values.length - 1));
}
const percentile = (sorted, q) => (sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))] : null);
function summarize(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return { n: values.length, min: sorted[0] ?? null, p25: percentile(sorted, 0.25), median: percentile(sorted, 0.5), p75: percentile(sorted, 0.75),
    max: sorted[sorted.length - 1] ?? null, mean: Number(mean(values).toFixed(1)), sd: Number(sd(values).toFixed(1)) };
}

/** Escapes nothing: every value is validated first, so generated SQL can never carry free text. */
function buildSql(calibration, { batch, rescoreTryouts = [] }) {
  const safe = /^[A-Za-z0-9_-]{1,64}$/;
  for (const row of calibration) {
    if (!safe.test(row.id)) throw new Error(`Unsafe question id: ${row.id}`);
    for (const key of ['a', 'b', 'c']) if (!Number.isFinite(row[key])) throw new Error(`Invalid ${key} for ${row.id}`);
  }
  if (!safe.test(batch)) throw new Error('Unsafe batch label');
  const lines = [
    '-- IRT item calibration. Review before running. Old values are kept in "QuestionIrtBackup" for rollback.',
    'BEGIN;',
    `CREATE TABLE IF NOT EXISTS "QuestionIrtBackup" (id text NOT NULL, batch text NOT NULL, irt_a double precision, irt_b double precision, irt_c double precision, "backedUpAt" timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (id,batch));`,
    `INSERT INTO "QuestionIrtBackup"(id,batch,irt_a,irt_b,irt_c) SELECT id,'${batch}',irt_a,irt_b,irt_c FROM "Question" WHERE id IN (${calibration.map((r) => `'${r.id}'`).join(',') || "''"}) ON CONFLICT DO NOTHING;`,
    'UPDATE "Question" q SET irt_a=v.a, irt_b=v.b, irt_c=v.c, "updatedAt"=now() FROM (VALUES',
    calibration.map((r) => `  ('${r.id}',${r.a},${r.b},${r.c})`).join(',\n') || "  ('',0,0,0)",
    ') AS v(id,a,b,c) WHERE q.id=v.id;',
  ];
  if (rescoreTryouts.length) lines.push('-- Scores of tryouts whose results are not yet published are recomputed by `irt-calibrate.cjs --apply --rescore`.');
  lines.push('COMMIT;', '-- Rollback: UPDATE "Question" q SET irt_a=b.irt_a, irt_b=b.irt_b, irt_c=b.irt_c FROM "QuestionIrtBackup" b WHERE b.id=q.id AND b.batch=\'' + batch + '\';');
  return lines.join('\n');
}

/**
 * Cohort standardization, per subtest: score = mean + sd * (θ - μ) / σ, clamped to [min, max].
 * μ and σ come from participants who answered at least one item correctly (abandoned/empty attempts would only
 * inflate σ); every participant is still scored with those constants. Run it once the exam is over, right before
 * results are published, because the scale is relative to the cohort.
 *
 * @param {Array<{attemptId:string, active:boolean, subtests:Array<{subtestId:string, theta:number}>}>} rows
 */
function standardizeSubtests(rows, options = {}) {
  const targetMean = options.mean ?? 500, targetSd = options.sd ?? 100, min = options.min ?? 200, max = options.max ?? 1000;
  const minN = options.minN ?? 10;
  const thetas = new Map();
  for (const row of rows) {
    if (!row.active) continue;
    for (const sub of row.subtests) {
      if (!thetas.has(sub.subtestId)) thetas.set(sub.subtestId, []);
      thetas.get(sub.subtestId).push(sub.theta);
    }
  }
  const stats = new Map();
  for (const [subtestId, values] of thetas) {
    const m = mean(values), sigma = sd(values);
    if (values.length < minN || !(sigma > 1e-6)) {
      throw new Error(`Cannot standardize subtest ${subtestId}: need at least ${minN} participants with a non-constant ability estimate (have ${values.length}).`);
    }
    stats.set(subtestId, { n: values.length, thetaMean: m, thetaSd: sigma });
  }
  const scoreOf = (subtestId, theta) => {
    const st = stats.get(subtestId);
    if (!st) throw new Error(`No standardization statistics for subtest ${subtestId}`);
    return Math.round(Math.max(min, Math.min(max, targetMean + targetSd * (theta - st.thetaMean) / st.thetaSd)));
  };
  const scored = rows.map((row) => {
    const subtests = row.subtests.map((sub) => ({ ...sub, score: scoreOf(sub.subtestId, sub.theta) }));
    const overall = subtests.length ? Math.round(Math.max(min, Math.min(max, mean(subtests.map((x) => x.score))))) : min;
    return { attemptId: row.attemptId, subtests, overall };
  });
  return { stats, scored, scale: { type: 'COHORT_STANDARD', mean: targetMean, sd: targetSd, min, max } };
}

module.exports = { standardizeSubtests, invNorm, normPdf, pearson, calibrateItems, summarize, mean, sd, buildSql, DIFFICULTY_PRIOR_B, DEFAULT_C, BOUNDS };
