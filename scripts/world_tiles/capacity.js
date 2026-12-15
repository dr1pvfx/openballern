// Scenario arithmetic shared by the standalone planner and tests.
// Hours are effective daily availability. All throughput is in tile-equivalents.
function capacity(p) {
  const pc = 3600 * p.pcHours / p.pcTime;
  const mac = 3600 * p.macHours / p.macTime;
  const paired = p.mode === 'paired';
  const home = paired ? Math.min(pc * 1.5, mac * 3) : pc + mac;
  const evaluations = p.slots * 3600 * p.hours / p.seconds;
  const vision = p.fraction ? evaluations * 100 / p.fraction : Infinity;
  const remote = paired || !p.slots ? 0 : Math.min(p.geometry, vision);
  const gross = home + remote;
  const accepted = Math.min(gross * p.yieldPct / 100, p.gate);
  const k = p.churn / 36500;
  const upkeep = p.target * k;
  const ceiling = k ? accepted / k : Infinity;
  // N[d+1] = N[d] + accepted - k*N[d]. All starting cells are unbuilt.
  const days = accepted <= upkeep ? Infinity :
    k ? Math.ceil(Math.log1p(-upkeep / accepted) / Math.log1p(-k)) :
    Math.ceil(p.target / accepted);
  const built = d => Math.min(p.target, k ? -ceiling * Math.expm1(d * Math.log1p(-k)) : accepted * d);
  let bottleneck = paired ? (pc * 1.5 < mac * 3 ? 'PC share' : 'Mac share') : 'Home workers';
  if (!paired && p.slots) bottleneck = vision < p.geometry ? 'Vision slots' : 'Geometry supply';
  if (gross * p.yieldPct / 100 >= p.gate) bottleneck = 'Validation & storage';
  // Invert the same recurrence to size the pipeline for a deadline.
  const horizon = Math.max(1, Math.round(p.years * 365));
  const required = Math.ceil(k ? p.target * k / -Math.expm1(horizon * Math.log1p(-k)) : p.target / horizon);
  const extra = p.yieldPct > 0 ? Math.max(0, required * 100 / p.yieldPct - home) : Infinity;
  const minSlots = extra === 0 || !p.fraction ? 0 :
    p.hours ? Math.ceil(extra * p.fraction * p.seconds / (100 * 3600 * p.hours)) : Infinity;
  const bytes = p.bytes * p.target;
  const floor = Math.min(p.target, Math.floor(p.budget * 1e9 / p.bytes));
  return {pc, mac, home, remote, gross, accepted, upkeep, ceiling, days, built, bottleneck, bytes, floor, required, extra, minSlots};
}
