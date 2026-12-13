import addon, {
  API_VERSION,
  Handle,
  math,
  isMathErr,
  isEmptyErr,
  failEmpty,
  echoConfig,
  echoAction,
  echoLevel,
  runAppraise,
  makeAdder,
  countIter,
  type Action,
  type Level,
  type MathErrData,
  type EmptyErrData,
} from './index.mjs';

const ver: number = API_VERSION;
const limit: number = math.MAX_LIMIT;
const cfg = echoConfig({ maxRetries: 2, customKey: 'k' });
const r: number = cfg.maxRetries;

const a1: Action = echoAction({ type: 'Idle' });
const a2: Action = echoAction({ type: 'MoveTo', targetX: 1, targetY: 2 });
if (a2.type === 'MoveTo') {
  const sum: number = a2.targetX + a2.targetY;
  void sum;
}

const lvl: Level = echoLevel(0);
const app = runAppraise(() => ({ score: 10 }));
const score: number = app.score;

const res = math.safeDiv(10, 2);
if (res.ok) {
  const okVal: number = res.value;
  void okVal;
} else {
  const errData: MathErrData = res.error;
  if (errData.tag === 'Overflow') {
    const lim: number = errData.limit;
    void lim;
  }
}

try {
  math.checkedDiv(1, 0);
} catch (err: unknown) {
  if (isMathErr(err)) {
    const data: MathErrData = err.data;
    void data;
  }
}

try {
  failEmpty();
} catch (err: unknown) {
  if (isEmptyErr(err)) {
    const data: EmptyErrData = err.data;
    const tag: 'EmptyErr' = data.tag;
    void tag;
  }
}

// @ts-expect-error Handle has a private constructor
new Handle();

const handle: Handle = Handle.fromSeed(1);
handle[Symbol.dispose]();

const fn = makeAdder(1);
fn[Symbol.dispose]();

const it = countIter(2);
it[Symbol.dispose]();

void [addon, ver, limit, r, a1, lvl, score];
