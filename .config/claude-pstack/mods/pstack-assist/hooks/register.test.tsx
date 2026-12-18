// mod の配線の性質。ここで on に置くフックはエンジンの代わりになる。
import type { On } from 'claude-code'
import { expect, mock, test, type Engine } from 'claude-code/testing'

import { AGENT_HELP } from './agent-help.fixture'
import { RECHECK_MS } from './health'
import { KEYCHAIN_ARGV, USAGE_API } from './probe'
import { DEFAULT_MODEL, FALLBACK_NOTE, seatArgv } from './seat'

const TOOL = 'mcp__pstack-assist__gemini_seat'
const ROOT = '/Users/u/.config/claude-pstack/apm_modules/cursor/plugins/harness/pstack/claude-code'
const ENGINE = { plugin: 'engine', tier: 'core' } as const

const BAND = {
  plugin: 'pstack-assist',
  component: 'AbovePrompt',
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 20,
    bodyColumns: 100,
    scroll: { offset: 0, bodyRows: 20 },
    view: {},
  },
} as const

type Spawned = { argv: readonly string[]; cwd?: string; input?: string }

// 偽のキーチェーンが返すトークン。利用量 API へのリクエストのヘッダー以外に出てはいけない
const TOKEN = 'tok-SECRET-4242'

/** 偽の Cursor の状態。テストの途中で書き換えてよい */
type Cursor = {
  agentMissing: boolean
  loggedIn: boolean
  models: string
  usageStatus: number
  apiPercent: number
}

function healthyCursor(): Cursor {
  return {
    agentMissing: false,
    loggedIn: true,
    models: `auto - Auto\n${DEFAULT_MODEL} - Gemini 4 Neon  Extra High`,
    usageStatus: 200,
    apiPercent: 1.2,
  }
}

// エンジンの代わり: 登録を受け付け、子プロセスは決めた出力と終了コードで答える
function engine(
  on: On,
  child: { stdout: string; stderr?: string; code: number | null } = { stdout: 'seat reply', code: 0 },
) {
  const tools: { name: string; isDeferred?: unknown; isConcurrencySafe?: unknown }[] = []
  const commands: string[] = []
  const spawned: Spawned[] = []
  const ran: { command: string; args?: string }[] = []
  const opened: string[] = []
  const toasts: string[] = []
  const logs: string[] = []
  const runs: (readonly string[])[] = []
  const fetches: { url: string; headers: Record<string, string>; body: unknown; redirect: unknown }[] = []
  const cursor = healthyCursor()
  const clock = mock.clock(on, { now: 0 })
  on('ui.log', (_, e) => {
    logs.push(JSON.stringify(e))
    return { value: undefined }
  })
  on('process.run', (_, e) => {
    runs.push(e.argv)
    const done = (stdout: string, exitCode = 0) => ({
      value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
    })
    if (e.argv.join(' ') === KEYCHAIN_ARGV.join(' ')) return done(`${TOKEN}\n`)
    if (e.argv[0] !== 'agent') return done('', 1)
    if (cursor.agentMissing) return { deny: 'spawn agent ENOENT' }
    const args = e.argv.slice(1).join(' ')
    if (args === '--help') return done(AGENT_HELP)
    if (args === 'status --format json') {
      const status = { isAuthenticated: cursor.loggedIn, userInfo: { email: 'person@example.com' } }
      return done(JSON.stringify(status), cursor.loggedIn ? 0 : 1)
    }
    if (args === '--list-models') return done(cursor.models)
    return done('', 1)
  })
  on('http.fetch', (_, e) => {
    const init = e.init ?? {}
    fetches.push({ url: e.url, headers: { ...(init.headers ?? {}) }, body: init.body, redirect: init.redirect })
    const answer = (status: number, body: unknown) => ({
      value: { status, ok: status >= 200 && status < 300, headers: {}, text: JSON.stringify(body) },
    })
    if (e.url.endsWith('/GetCurrentPeriodUsage')) {
      return answer(cursor.usageStatus, { planUsage: { apiPercentUsed: cursor.apiPercent } })
    }
    return answer(200, { noUsageBasedAllowed: true })
  })
  on('ui.toast', (_, e) => {
    toasts.push(JSON.stringify(e))
    return { value: undefined }
  })
  on('tool.register', (_, e) => {
    tools.push(e)
    return { value: { tool: `mcp__pstack-assist__${e.name}` } }
  })
  on('command.register', (_, e) => {
    commands.push(e.name)
    return { value: { command: e.name } }
  })
  on('command.list', () => ({
    value: [
      { name: 'pstack:arena', description: 'Bakeoff across models', source: 'plugin', plugin: 'pstack' },
      { name: 'pstack:principle-prove-it-works', description: 'p', source: 'plugin', plugin: 'pstack' },
      { name: 'my:yomiyasu', description: 'y', source: 'plugin', plugin: 'my' },
      { name: 'commit', description: 'c', source: 'builtin' },
    ],
  }))
  on('command.run', (_, e) => {
    ran.push({ command: e.command, args: e.args })
    return {}
  })
  on('ui.open', (_, e) => {
    opened.push(e.id)
    return { value: { isPlaced: true } }
  })
  const closed: string[] = []
  on('ui.panes', () => ({ value: opened.filter(id => !closed.includes(id)).map(id => ({ id, title: 'pstack', isShown: true, isFocused: false, isPlaced: true })) }))
  on('ui.close', (_, e) => {
    closed.push(e.id)
    return { value: undefined }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('process.spawn', async function* (_, e) {
    spawned.push({ argv: e.argv, cwd: e.cwd, input: e.input })
    if (child.stdout !== '') yield { stream: 'stdout' as const, text: child.stdout }
    if (child.stderr) yield { stream: 'stderr' as const, text: child.stderr }
    return { value: { code: child.code, signal: child.code === null ? 'SIGKILL' : null } }
  })
  on('tool.call', () => ({ result: {} }))
  on('agent.spawn', (_, e) => ({ model: e.model ?? 'claude-opus-5-5', agentId: `id-${e.tool_use_id}` }))
  on('agent.report', (_, e) => ({ text: e.text }))
  on('skill.prompt', (_, e) => ({ text: e.text }))
  return { tools, commands, spawned, ran, opened, closed, toasts, logs, runs, fetches, cursor, clock }
}

// 非同期の連鎖（タイマー、子プロセス、HTTP、状態の書き込み）が進むまで待つ。条件が成り立たなければ失敗する
async function until(condition: () => boolean | Promise<boolean>): Promise<void> {
  for (let i = 0; i < 2000; i++) {
    if (await condition()) return
    await Promise.resolve()
  }
  throw new Error('条件が成り立たなかった')
}

// 起動直後の確認を走らせ、帯に結果が出るまで待つ
async function checked($: Engine, seen: { clock: { advance: (ms: number) => Promise<unknown> } }): Promise<void> {
  await seen.clock.advance(1)
  await until(async () => !(await bandText($)).includes('gemini: 確認中'))
}

async function paneText($: Engine, page?: 'flow' | 'ask' | 'skills' | 'status'): Promise<string> {
  const ui = await $.ui.mount({
    plugin: 'pstack-assist',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'pstack-help',
    props: {
      title: 'pstack',
      isFocused: false,
      bodyColumns: 100,
      placement: 'dock',
      scroll: { offset: 0, bodyRows: 80 },
      view: {},
    },
  })
  if (page !== undefined && (await ui.find({ key: `page-${page}` })) !== undefined) await ui.press({ key: `page-${page}` })
  const texts = await ui.findAll({ type: 'Text' })
  await ui.unmount()
  return texts.map(one => one.text).join('\n')
}

function seat($: Engine, id: string, extra: Record<string, unknown> = {}) {
  return $.tool.run({ tool: TOOL, tool_use_id: id, brief: 'b', workspace: '/w', access: 'read', ...extra })
}

function denied(out: unknown): string {
  return typeof out === 'object' && out !== null && 'deny' in out ? String((out as { deny: unknown }).deny) : ''
}

async function start($: Engine) {
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true })
}

function run($: Engine, command: string, args = '') {
  return $.command.run({
    command,
    args,
    origin: { kind: 'composer' },
    presentation: { isFullscreen: false, columns: 100 },
  } as Parameters<Engine['command']['run']>[0])
}

async function bandText($: Engine): Promise<string> {
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  const texts = await ui.findAll({ type: 'Text' })
  await ui.unmount()
  return texts.map(one => one.text).join('\n')
}

test('起動時に、プロンプトに載るツールと 2 つのコマンドを登録する', async ($, on) => {
  const seen = engine(on)
  await start($)
  expect(seen.tools.map(one => one.name)).toEqual(['gemini_seat'])
  expect(seen.tools[0]?.isDeferred).toBe(false)
  expect(seen.tools[0]?.isConcurrencySafe).toBe(true)
  expect(seen.commands.sort()).toEqual(['pm', 'pstack-help'])
})

test('gemini_seat は agent -p を argv どおりに起動し、指示を標準入力で渡して返答を返す', async ($, on) => {
  const seen = engine(on, { stdout: '\n PONG \n', code: 0 })
  await start($)
  for (const access of ['read', 'write'] as const) {
    const input = { brief: 'judge these', workspace: '/repo/wt', access }
    const out = await $.tool.run({ tool: TOOL, tool_use_id: `t-${access}`, ...input })
    const spawned = seen.spawned.at(-1)
    expect(spawned?.argv).toEqual(seatArgv('agent', { ...input, model: 'gemini-4-neon-xhigh' }))
    expect(spawned?.input).toBe('judge these')
    expect(spawned?.cwd).toBe('/repo/wt')
    // 登録したツールの result は文字列か配列でなければ、エンジンが出力の形の誤りとして拒む
    expect('deny' in out && out.deny).toBeFalsy()
    expect('result' in out ? out.result : undefined).toBe('PONG')
  }
})

test('Cursor が失敗したら、Agent へ切り替える指示をエラーで返す', async ($, on) => {
  engine(on, { stdout: '', stderr: 'Error: unknown model', code: 1 })
  await start($)
  const out = await $.tool.run({ tool: TOOL, tool_use_id: 'x', brief: 'b', workspace: '/w', access: 'read' })
  expect('deny' in out ? out.deny : '').toContain(FALLBACK_NOTE)
  expect('deny' in out ? out.deny : '').toContain('unknown model')
})

test('定義域の外の入力は、子を起動せずに理由を返す', async ($, on) => {
  const seen = engine(on)
  await start($)
  const out = await $.tool.run({ tool: TOOL, tool_use_id: 'y', brief: 'b', workspace: 'relative', access: 'read' })
  expect('deny' in out ? out.deny : '').toContain('workspace')
  expect(seen.spawned.length).toBe(0)
})

test('帯は、メインの会話が開いた playbook と使ったスキルを出し、サブエージェントの読み込みは数えない', async ($, on) => {
  engine(on)
  await start($)
  await $.tool.call({ tool: 'Read', file_path: `${ROOT}/skills/poteto-mode/playbooks/bug-fix.md` })
  await $.tool.call({ tool: 'Read', file_path: `${ROOT}/skills/poteto-mode/playbooks/feature.md`, agentId: 'sub' })
  await $.skill.prompt({ skill: 'pstack:arena', text: 'x' })
  const text = await bandText($)
  expect(text).toContain('pstack')
  expect(text).toContain('playbook: Bug fix · skill: arena')
  expect(text).not.toContain('Feature')
})

test('帯は、Agent と Cursor のサブエージェントの状態とモデルを出す', async ($, on) => {
  engine(on)
  await start($)
  const base = {
    prompt: 'p',
    subagentType: 'pstack:poteto-agent',
    provider: ENGINE,
    parentModel: 'claude-opus-5-5',
    background: true,
    fork: false,
  }
  await $.agent.spawn({ ...base, tool_use_id: 'f', description: 'runner', model: 'claude-fable-5-2-high' })
  await $.agent.spawn({ ...base, tool_use_id: 'o', description: 'runner' })
  await $.agent.report({ agentId: 'id-o', subagentType: 'pstack:poteto-agent', provider: ENGINE, status: 'completed', text: 'ok' })
  await $.tool.run({ tool: TOOL, tool_use_id: 'g', brief: 'b', workspace: '/w', access: 'read' })
  const text = await bandText($)
  expect(text).toContain('Fable ●')
  expect(text).toContain('Opus ✓')
  expect(text).toContain('Gemini ✓')
})

test('Bash で読んだ playbook も帯に出す', async ($, on) => {
  engine(on)
  await start($)
  await $.tool.call({ tool: 'Bash', command: `cat ${ROOT}/skills/poteto-mode/playbooks/perf-issue.md` })
  expect(await bandText($)).toContain('playbook: Perf issue')
})

test('pstack と無関係なファイルを読んでも、進行の状態を書かない', async ($, on) => {
  engine(on)
  let writes = 0
  on('state.set', (_, e, next) => {
    if (e.key === 'activity') writes += 1
    return next(e)
  })
  await start($)
  await $.tool.call({ tool: 'Read', file_path: '/repo/src/main.ts' })
  await $.tool.call({ tool: 'Bash', command: 'git status' })
  expect(writes).toBe(0)
})

test('/clear で session が終わると、帯の進行を消す', async ($, on) => {
  engine(on)
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  await start($)
  await $.tool.call({ tool: 'Read', file_path: `${ROOT}/skills/poteto-mode/playbooks/bug-fix.md` })
  await $.session.end({ reason: 'clear', sessionId: 's1' } as Parameters<Engine['session']['end']>[0])
  expect(await bandText($)).not.toContain('Bug fix')
})

test('まだ何も始めていないときは、帯に始め方を出す', async ($, on) => {
  engine(on)
  await start($)
  expect(await bandText($)).toContain('/pm')
})

test('システムプロンプトの末尾に、Gemini エージェントをツールで動かす規則を加える', async ($, on) => {
  engine(on)
  on('prompt.compose', () => ({ sections: [{ id: 'core', text: 'core', scope: 'shared' as const }] }))
  await start($)
  const { sections } = await $.prompt.compose({
    model: 'claude-opus-5-5',
    promptModel: 'claude-opus-5-5',
    surfaces: ['terminal'],
    tools: [],
    outputStyle: null,
    traits: [],
  })
  const last = sections.at(-1)
  expect(sections[0]?.id).toBe('core')
  expect(last?.scope).toBe('session')
  expect(last?.text).toContain(TOOL)
  expect(last?.text).toContain('pstack の Gemini エージェント')
})

test('/pm は引数を poteto-mode に渡し、引数が無ければ使い方だけを返す', async ($, on) => {
  const seen = engine(on)
  await start($)
  await run($, 'pm', 'fix the flaky test')
  // /pm はタイマーでフックの外へ出てから poteto-mode を始める
  const started = () => seen.ran.some(one => one.command === 'pstack:poteto-mode' && one.args === 'fix the flaky test')
  await seen.clock.advance(1)
  for (let i = 0; i < 50 && !started(); i++) await Promise.resolve()
  expect(seen.toasts).toEqual([])
  expect(started()).toBe(true)
  const before = seen.ran.length
  const bare = await run($, 'pm', '  ')
  expect(bare.text).toContain('/pm')
  await seen.clock.advance(1)
  for (let i = 0; i < 50; i++) await Promise.resolve()
  expect(seen.ran.length).toBe(before)
})

test('/pstack-help はペインを開閉し、どのページも今の進行と Gemini の状態を先頭に出す', async ($, on) => {
  const seen = engine(on)
  await start($)
  await checked($, seen)
  await run($, 'pstack-help')
  expect(seen.opened).toContain('pstack-help')
  for (const page of ['flow', 'ask', 'skills', 'status'] as const) {
    const [context, health] = (await paneText($, page)).split('\n')
    expect(context).toContain('始め方: /pm')
    expect(health).toContain('gemini: ok · API 1%')
  }
  await run($, 'pstack-help')
  expect(seen.closed).toContain('pstack-help')
})

test('ペインは流れのページから始まり、選んだページの文だけを出す', async ($, on) => {
  engine(on)
  await start($)
  const marks = {
    flow: '機能を追加するとき',
    ask: '依頼に書くこと',
    skills: '/pstack:arena: 同じ課題を',
    status: 'このモードの決まり',
  }
  const pages = ['flow', 'ask', 'skills', 'status'] as const
  for (const page of [undefined, ...pages] as const) {
    const text = await paneText($, page)
    for (const other of pages) expect(text.includes(marks[other])).toBe(other === (page ?? 'flow'))
  }
  const skills = await paneText($, 'skills')
  expect(skills).toContain('/my:yomiyasu: ')
  expect(skills).not.toContain('principle-prove-it-works')
})

test('流れのページは、全体、機能追加、バグ修正の順に、1 からの連番の手順を出す', async ($, on) => {
  engine(on)
  await start($)
  const lines = (await paneText($)).split('\n').map(line => line.trim())
  const at = ['全体の流れ', '機能を追加するとき', 'バグを直すとき'].map(heading => lines.indexOf(heading))
  expect(at).not.toContain(-1)
  expect(at).toEqual([...at].sort((a, b) => a - b))
  const counts = [4, 6, 4]
  at.forEach((from, index) => {
    const numbers = lines.slice(from, at[index + 1] ?? lines.length).filter(line => /^\d+\.$/.test(line))
    expect(numbers).toEqual(Array.from({ length: counts[index] ?? 0 }, (_, n) => `${n + 1}.`))
  })
})

test('起動すると Gemini エージェントを確かめ、帯に ok と API 枠の使用率を出す', async ($, on) => {
  const seen = engine(on)
  await start($)
  expect(await bandText($)).toContain('gemini: 確認中')
  await checked($, seen)
  expect(await bandText($)).toContain('gemini: ok · API 1%')
  const commands = seen.runs.map(argv => argv.join(' '))
  expect(commands).toContain('agent --help')
  expect(commands).toContain('agent status --format json')
  expect(commands).toContain('agent --list-models')
  expect(seen.fetches.map(one => one.url).sort()).toEqual([`${USAGE_API}/GetCurrentPeriodUsage`, `${USAGE_API}/GetHardLimit`])
  for (const fetch of seen.fetches) {
    expect(fetch.headers.Authorization).toBe(`Bearer ${TOKEN}`)
    expect(fetch.redirect).toBe('manual')
  }
})

test('トークンとメールアドレスは、利用量 API へのヘッダーの外に出ない', async ($, on) => {
  const seen = engine(on, { stdout: '', stderr: 'boom', code: 1 })
  const written: string[] = []
  on('state.set', (_, e, next) => {
    written.push(JSON.stringify(e.value))
    return next(e)
  })
  await start($)
  await checked($, seen)
  const outs = [await seat($, 'a'), await seat($, 'b', { workspace: 'relative' })]
  // 利用量 API の失敗の経路も通す。理由の文は状態に書かれ、帯とペインに出る
  seen.cursor.usageStatus = 401
  await seen.clock.advance(10 * 60_000)
  await until(async () => (await bandText($)).includes('API ?'))
  seen.cursor.loggedIn = false
  await seen.clock.advance(10 * 60_000)
  await until(async () => (await bandText($)).includes('未ログイン'))
  outs.push(await seat($, 'c'))
  const visible = [
    ...written,
    ...seen.logs,
    ...seen.toasts,
    ...outs.map(out => JSON.stringify(out)),
    ...seen.fetches.map(one => JSON.stringify(one.body)),
    await bandText($),
    await paneText($),
    await paneText($, 'status'),
  ].join('\n')
  expect(visible).not.toContain('SECRET')
  expect(visible).not.toContain('person@example.com')
})

test('未ログインなら帯に ✗ を出し、agent -p を起動せずに切り替えの指示を返す', async ($, on) => {
  const seen = engine(on)
  seen.cursor.loggedIn = false
  await start($)
  await checked($, seen)
  expect(await bandText($)).toContain('gemini: ✗ 未ログイン')
  const out = denied(await seat($, 'x'))
  expect(out).toContain(FALLBACK_NOTE)
  expect(out).toContain('agent login')
  expect(seen.spawned.length).toBe(0)
  expect(await paneText($, 'status')).toContain('Agent へ回した回数: 1')
})

test('ログインし直すと、RECHECK_MS 後の次の呼び出しで確かめ直して動かす', async ($, on) => {
  const seen = engine(on, { stdout: 'PONG', code: 0 })
  seen.cursor.loggedIn = false
  await start($)
  await checked($, seen)
  seen.cursor.loggedIn = true
  expect(denied(await seat($, 'early'))).toContain('agent login')
  await seen.clock.advance(RECHECK_MS)
  const out = await seat($, 'later')
  expect(denied(out)).toBe('')
  expect('result' in out ? out.result : undefined).toBe('PONG')
  expect(seen.spawned.length).toBe(1)
  expect(await bandText($)).toContain('gemini: ok')
})

test('呼び出しが失敗したら回数を数えて確かめ直し、入力の誤りでは数えない', async ($, on) => {
  const seen = engine(on, { stdout: '', stderr: 'Error: rate limited', code: 1 })
  await start($)
  await checked($, seen)
  const before = seen.runs.length
  expect(denied(await seat($, 'f'))).toContain('rate limited')
  await until(() => seen.runs.length > before)
  await seat($, 'bad', { workspace: 'relative' })
  const pane = await paneText($, 'status')
  expect(pane).toContain('Agent へ回した回数: 1')
  expect(pane).toContain('終了コード 1')
  expect(pane).not.toContain('rate limited')
})

test('API 枠を使い切っても呼び出しは止めず、その状態で失敗したら RECHECK_MS の間は止める', async ($, on) => {
  const seen = engine(on, { stdout: '', stderr: 'quota', code: 1 })
  seen.cursor.apiPercent = 100
  await start($)
  await checked($, seen)
  expect(await bandText($)).toContain('gemini: ⚠ API 100%')
  await seat($, 'first')
  expect(seen.spawned.length).toBe(1)
  // 失敗の直後の確かめ直しが終わっても、止めた状態は残る
  const runsAfterFirst = seen.runs.length
  await until(() => seen.runs.length >= runsAfterFirst && seen.fetches.length >= 4)
  for (let i = 0; i < 200; i++) await Promise.resolve()
  expect(await bandText($)).toContain('API 枠を使い切った')
  expect(denied(await seat($, 'second'))).toContain('API 枠')
  expect(seen.spawned.length).toBe(1)
  await seen.clock.advance(RECHECK_MS)
  await seat($, 'third')
  expect(seen.spawned.length).toBe(2)
})

test('利用量 API が 401 を返しても呼び出しは止めず、帯は API ? を出す', async ($, on) => {
  const seen = engine(on)
  seen.cursor.usageStatus = 401
  await start($)
  await checked($, seen)
  expect(await bandText($)).toContain('gemini: ok · API ?')
  expect(await paneText($, 'status')).toContain('HTTP 401')
  await seat($, 's')
  expect(seen.spawned.length).toBe(1)
})

test('agent を起動できないときは帯に ✗ を出し、呼び出しを止める', async ($, on) => {
  const seen = engine(on)
  seen.cursor.agentMissing = true
  await start($)
  await checked($, seen)
  expect(await bandText($)).toContain('gemini: ✗ agent を起動できない')
  expect(denied(await seat($, 's'))).toContain(FALLBACK_NOTE)
  expect(seen.spawned.length).toBe(0)
})

test('並べて呼んでも、確かめ直しは 1 回にまとめる', async ($, on) => {
  const seen = engine(on)
  seen.cursor.loggedIn = false
  await start($)
  await checked($, seen)
  await seen.clock.advance(RECHECK_MS)
  const helps = () => seen.runs.filter(argv => argv.join(' ') === 'agent --help').length
  const before = helps()
  const outs = await Promise.all([seat($, 'p1'), seat($, 'p2'), seat($, 'p3')])
  expect(helps()).toBe(before + 1)
  for (const out of outs) expect(denied(out)).toContain('agent login')
})

test('ペインに Gemini エージェントの状態と、確かめ直すボタンを出す', async ($, on) => {
  const seen = engine(on)
  await start($)
  await checked($, seen)
  const pane = await paneText($, 'status')
  expect(pane).toContain('Gemini エージェント')
  expect(pane).toContain('gemini: ok · API 1%')
  expect(pane).toContain('Agent へ回した回数: 0')
})

test('使い方のボタンは、入力欄からでも押せる ctrl+x b の割り当てを持ち、押すとペインを開閉する', async ($, on) => {
  const seen = engine(on)
  await start($)
  const band = await $.ui.mount({ ...BAND, surface: 'terminal' })
  const [help] = await band.findAll({ type: 'Button' })
  // hotkey は帯にフォーカスがあるときしか効かないので持たせない
  expect(help?.props).toMatchObject({ key: 'help', action: 'app:cycleDiffBase', label: '使い方（ctrl+x b）' })
  expect(help?.props.hotkey).toBe(undefined)
  await $.ui.press({ plugin: 'pstack-assist', key: 'help' })
  await band.unmount()
  expect(seen.opened).toContain('pstack-help')
  const pane = await $.ui.mount({
    plugin: 'pstack-assist',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'pstack-help',
    props: { title: 'pstack', isFocused: false, bodyColumns: 100, placement: 'dock', scroll: { offset: 0, bodyRows: 80 }, view: {} },
  })
  const close = (await pane.findAll({ type: 'Button' })).find(one => one.props.key === 'close')
  expect(close?.props.action).toBe('app:cycleDiffBase')
  await $.ui.press({ plugin: 'pstack-assist', key: 'close', requestId: 'pstack-help' })
  await pane.unmount()
  expect(seen.closed).toContain('pstack-help')
})
