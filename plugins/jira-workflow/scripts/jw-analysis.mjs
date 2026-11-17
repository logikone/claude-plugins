import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFileSync, statSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const operations = ['groom-backlog', 'review-hierarchy'];
const config = fileURLToPath(new URL('./jw-config.sh', import.meta.url));

function requireValue(condition, reason) {
  if (!condition) throw new Error(reason);
}

function options(args, names) {
  const values = new Map();
  for (let i = 0; i < args.length; i += 2) {
    const name = args[i];
    requireValue(names.includes(name) && !values.has(name) && args[i + 1], 'invalid options');
    values.set(name, args[i + 1]);
  }
  return values;
}

// Bound each command separately. Stop descendants that still hold stdout open.
function probe(command, args, failure) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, {
      cwd: process.env.CLAUDE_PROJECT_DIR || process.cwd(),
      stdio: ['ignore', 'pipe', 'ignore'],
      detached: true,
    });
    const chunks = [];
    let bytes = 0;
    function stop() {
      if (child.pid) {
        try { process.kill(-child.pid, 'SIGKILL'); } catch { /* The group already exited. */ }
      }
      child.stdout.destroy();
      reject(new Error(failure));
    }
    const timer = setTimeout(stop, 5000);
    child.stdout.on('data', chunk => {
      bytes += chunk.length;
      if (bytes > 1024 * 1024) stop();
      else chunks.push(chunk);
    });
    child.on('error', () => {
      clearTimeout(timer);
      reject(new Error(failure));
    });
    child.on('close', code => {
      clearTimeout(timer);
      if (code === 0) resolve(Buffer.concat(chunks).toString('utf8'));
      else reject(new Error(failure));
    });
  });
}

function parse(text, reason) {
  try { return JSON.parse(text); } catch { throw new Error(reason); }
}

function object(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function decision(route, reason) {
  return { route, reason, line: `analysis route: ${route} (${reason})` };
}

async function route(operation, args) {
  requireValue(operations.includes(operation), 'unsupported operation');
  const flags = options(args, ['--project', '--bytes']);
  const project = flags.get('--project');
  requireValue(project, 'missing project');
  const bytes = flags.get('--bytes') ?? '0';
  requireValue(/^\d+$/.test(bytes), 'invalid byte count');
  requireValue(Number(bytes) <= 32768, 'evidence exceeds 32768 bytes');

  const policy = await probe('bash', [config, 'codex-offload', project], 'config unavailable');
  requireValue(policy.trim() === 'yes', 'project opted out');
  const listing = parse(await probe('claude', ['plugin', 'list', '--json'], 'listing failed'), 'invalid listing');
  requireValue(Array.isArray(listing) && listing.every(row => object(row)
    && typeof row.id === 'string' && typeof row.enabled === 'boolean'), 'invalid listing');
  const rows = listing.filter(row => row.id === 'codex@openai-codex' && row.enabled);
  requireValue(rows.length === 1, 'no unique enabled plugin');
  const [row] = rows;
  requireValue(!row.error && (row.errors == null || (Array.isArray(row.errors) && !row.errors.length)), 'plugin error');
  const root = row.readFromFolder ?? row.installPath;
  requireValue(typeof root === 'string' && isAbsolute(root), 'invalid plugin root');
  const companion = join(root, 'scripts', 'codex-companion.mjs');
  requireValue(statSync(companion, { throwIfNoEntry: false })?.isFile(), 'missing companion');
  const setup = parse(await probe('node', [companion, 'setup', '--json'], 'setup failed'), 'invalid setup');
  requireValue(setup?.ready === true, 'plugin not ready');
  return { ...decision('codex', 'ready'), companion };
}

function read(path, reason) {
  try {
    return new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(readFileSync(path));
  } catch {
    throw new Error(reason);
  }
}

function fields(value, required, optional = []) {
  return object(value) && required.every(key => Object.hasOwn(value, key))
    && Object.keys(value).every(key => required.includes(key) || optional.includes(key));
}

function allowedCodes(values, vocabulary) {
  return Array.isArray(values) && values.every(code => vocabulary.includes(code))
    && new Set(values).size === values.length;
}

function validate(operation, id, path, args) {
  requireValue(operations.includes(operation), 'unsupported operation');
  requireValue(id && path, 'missing request ID or result file');
  const flags = options(args, ['--allowed', '--evidence']);
  const lines = read(flags.get('--allowed'), 'cannot read allowed refs').split(/\r?\n/);
  if (lines.at(-1) === '') lines.pop();
  const allowed = new Set(lines);
  requireValue(!allowed.has('') && allowed.size === lines.length, 'invalid allowed refs');
  const evidence = flags.has('--evidence') ? read(flags.get('--evidence'), 'cannot read evidence') : '';
  const result = parse(read(path, 'cannot read result'), 'expected one JSON object');
  requireValue(fields(result, ['operation', 'request_id', 'items']), 'invalid result fields');
  requireValue(result.operation === operation, 'wrong operation');
  requireValue(result.request_id === id, 'wrong request ID');
  requireValue(Array.isArray(result.items), 'invalid items');
  const seen = new Set();
  for (const item of result.items) {
    requireValue(object(item) && allowed.has(item.ref), 'unknown ref');
    requireValue(!seen.has(item.ref), 'duplicate ref');
    seen.add(item.ref);
    requireValue(Array.isArray(item.quotes) && item.quotes.every(quote =>
      typeof quote === 'string' && quote.length > 0 && evidence.includes(quote)), 'invalid evidence quote');
    if (operation === 'groom-backlog') {
      requireValue(fields(item, ['ref', 'quotes', 'gaps', 'invest', 'draft_ac']), 'invalid groom fields');
      requireValue(allowedCodes(item.gaps, ['description', 'ac', 'points', 'epic', 'assignee']), 'invalid gap');
      requireValue(allowedCodes(item.invest, ['independent', 'negotiable', 'valuable', 'estimable', 'small', 'testable']), 'invalid INVEST flag');
      requireValue(item.draft_ac === null || (typeof item.draft_ac === 'string' && item.draft_ac.trim()), 'invalid draft');
    } else {
      // The review plan checks the action vocabulary and issue relationships against the report.
      requireValue(fields(item, ['ref', 'quotes', 'proposals', 'reason']), 'invalid review fields');
      requireValue(Array.isArray(item.proposals) && item.proposals.every(proposal =>
        fields(proposal, ['kind', 'title', 'rationale', 'evidence', 'actions'], ['covers'])), 'invalid proposals');
      requireValue(item.proposals.length ? item.reason === null :
        typeof item.reason === 'string' && item.reason.trim() && !/[\r\n]/.test(item.reason), 'invalid review reason');
    }
  }
  requireValue(seen.size === allowed.size, 'missing ref');
}

const [command, ...args] = process.argv.slice(2);
try {
  if (command === 'route') console.log(JSON.stringify(await route(args[0], args.slice(1))));
  else if (command === 'request-id' && !args.length) console.log(randomUUID());
  else if (command === 'validate') validate(args[0], args[1], args[2], args.slice(3));
  else throw new Error('expected route, request-id, or validate');
} catch (error) {
  // An OS error can contain a supplied path. Keep paths and diagnostics out of route decisions.
  const reason = error.code ? 'helper unavailable' : error.message;
  if (command === 'route') console.log(JSON.stringify(decision('local', reason)));
  else {
    console.error(reason);
    process.exitCode = 1;
  }
}
