// Gemini エージェントを動かせるかの判定と、監視の状態遷移の性質。
import { expect, test } from 'claude-code/testing'

import type { GeminiHealth, Monitor } from '../types'
import { AGENT_HELP } from './agent-help.fixture'
import {
  INITIAL_MONITOR,
  RECHECK_MS,
  REQUIRED_FLAGS,
  WARN_PERCENT,
  blocksSeat,
  healthLine,
  healthTone,
  judge,
  missingFlags,
  modelListed,
  needsRecheck,
  parseAuth,
  parseUsage,
  step,
  type MonitorEvent,
  type Probe,
} from './health'
import { DEFAULT_MODEL, seatArgv } from './seat'

function lcg(seed: number): () => number {
  let s = seed >>> 0
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

function pick<T>(r: () => number, xs: readonly T[]): T {
  return xs[Math.floor(r() * xs.length)] as T
}

const MODELS = `Available models

auto - Auto
gemini-4-neon-high - Gemini 4 Neon  High
${DEFAULT_MODEL} - Gemini 4 Neon  Extra High
claude-opus-5-5 - Opus 5.5`

const USAGE = JSON.stringify({
  billingCycleEnd: '1798593222000',
  planUsage: { limit: 2000, apiPercentUsed: 1.2, autoPercentUsed: 0.09 },
  enabled: true,
})

function ran(stdout: string, code = 0) {
  return { kind: 'ran' as const, code, stdout, stderr: '' }
}

function okProbe(): Probe {
  return {
    help: ran(AGENT_HELP),
    status: ran(JSON.stringify({ isAuthenticated: true })),
    models: ran(MODELS),
    usage: { kind: 'read', apiPercent: 1.2, onDemand: false },
  }
}

// フラグの定義行（行頭の空白、任意の短い形、フラグ）を消す
function dropDefinition(help: string, flag: string): string {
  return help
    .split('\n')
    .filter(line => !new RegExp(`^\\s*(?:-[A-Za-z], )?${flag}(?=[\\s=,]|$)`).test(line))
    .join('\n')
}

test('実物のヘルプでは欠けたフラグが無く、定義行を消したフラグをちょうど拾う', () => {
  expect(missingFlags(AGENT_HELP)).toEqual([])
  const r = lcg(5)
  for (let i = 0; i < 300; i++) {
    const removed = REQUIRED_FLAGS.filter(() => r() < 0.3)
    const text = removed.reduce(dropDefinition, AGENT_HELP)
    expect(missingFlags(text).sort()).toEqual([...removed].sort())
  }
})

test('説明文の中のフラグの言及は、定義として数えない', () => {
  // 実物のヘルプは --stream-partial-output の説明に --print を、--yolo の説明に --force を含む
  expect(AGENT_HELP).toContain('with --print and')
  expect(AGENT_HELP).toContain('Alias for --force')
  expect(missingFlags(dropDefinition(AGENT_HELP, '--print'))).toEqual(['--print'])
  expect(missingFlags(dropDefinition(AGENT_HELP, '--force'))).toEqual(['--force'])
})

test('agent -p の argv が使う長いフラグは、どれも REQUIRED_FLAGS に入っている', () => {
  for (const access of ['read', 'write'] as const) {
    const argv = seatArgv('agent', { brief: 'x', workspace: '/w', access, model: DEFAULT_MODEL })
    const used = argv.map(arg => (arg === '-p' ? '--print' : arg)).filter(arg => arg.startsWith('--'))
    for (const flag of used) expect(REQUIRED_FLAGS as readonly string[]).toContain(flag)
  }
})

test('ログインの状態は JSON の isAuthenticated だけで決め、読めなければ null', () => {
  expect(parseAuth(JSON.stringify({ isAuthenticated: true, userInfo: {} }))).toBe(true)
  expect(parseAuth(JSON.stringify({ isAuthenticated: false }))).toBe(false)
  expect(parseAuth('✓ Logged in')).toBe(null)
  expect(parseAuth(JSON.stringify({ isAuthenticated: 'yes' }))).toBe(null)
})

test('モデル一覧は行頭のスラッグが完全に一致したときだけ載っているとみなす', () => {
  expect(modelListed(MODELS, DEFAULT_MODEL)).toBe(true)
  expect(modelListed(MODELS, 'gemini-4-neon')).toBe(false)
  expect(modelListed(MODELS, 'gemini-4-neon-xhig')).toBe(false)
  expect(modelListed(MODELS.replace(DEFAULT_MODEL, 'gemini-5-neon-xhigh'), DEFAULT_MODEL)).toBe(false)
})

test('利用量の応答から API 枠の使用率と従量課金の有無を取る', () => {
  expect(parseUsage(USAGE, JSON.stringify({ noUsageBasedAllowed: true }))).toEqual({
    ok: true,
    value: { apiPercent: 1.2, onDemand: false },
  })
  expect(parseUsage(USAGE, JSON.stringify({ hardLimit: 50 }))).toEqual({ ok: true, value: { apiPercent: 1.2, onDemand: true } })
  expect(parseUsage(USAGE, JSON.stringify({ hardLimit: 0 }))).toEqual({ ok: true, value: { apiPercent: 1.2, onDemand: false } })
  expect(parseUsage(USAGE, '{}')).toEqual({ ok: true, value: { apiPercent: 1.2, onDemand: false } })
  expect(parseUsage('{}', '{}').ok).toBe(false)
  expect(parseUsage(JSON.stringify({ planUsage: { apiPercentUsed: 'x' } }), '{}').ok).toBe(false)
  expect(parseUsage('not json', '{}').ok).toBe(false)
})

// 判定の優先順。前にあるものほど先に効く
const ORDER = ['agent-missing', 'cli-changed', 'logged-out', 'model-missing'] as const

test('判定は、壊れた項目のうち優先順で最初の理由を返し、壊れていなければ ok を返す', () => {
  const r = lcg(9)
  for (let i = 0; i < 500; i++) {
    const probe = okProbe()
    const broken = new Set(ORDER.filter(() => r() < 0.35))
    if (broken.has('cli-changed')) probe.help = ran(dropDefinition(AGENT_HELP, pick(r, REQUIRED_FLAGS)))
    if (broken.has('agent-missing')) probe.help = { kind: 'missing' }
    if (broken.has('logged-out')) probe.status = ran(JSON.stringify({ isAuthenticated: false }), 1)
    if (broken.has('model-missing')) probe.models = ran(MODELS.replace(DEFAULT_MODEL, 'gemini-x'))
    probe.usage = { kind: 'read', apiPercent: r() * 150, onDemand: r() < 0.5 }
    const health = judge(probe, 42)
    const first = ORDER.find(problem => broken.has(problem))
    if (first === undefined) expect(health.kind).toBe('ok')
    else expect(health.kind === 'unusable' && health.problem).toBe(first)
  }
})

test('API 枠の使用率は、どれだけ高くても判定だけでは呼び出しを止めない', () => {
  for (const apiPercent of [0, WARN_PERCENT, 99.9, 100, 250]) {
    const probe = okProbe()
    probe.usage = { kind: 'read', apiPercent, onDemand: false }
    expect(blocksSeat(judge(probe, 1), DEFAULT_MODEL)).toBe(null)
  }
})

test('確かめられなかった項目では止めず、ok の note に理由を残す', () => {
  const probe = okProbe()
  probe.help = { kind: 'unfinished' }
  probe.status = ran('network error', 1)
  probe.models = ran('', 1)
  probe.usage = { kind: 'failed', reason: '利用量を読めなかった（HTTP 401）' }
  const health = judge(probe, 1)
  expect(health.kind).toBe('ok')
  if (health.kind !== 'ok') return
  expect(health.apiPercent).toBe(null)
  expect(health.note).toContain('HTTP 401')
  expect(health.note).toContain('agent --help')
})

test('判定の結果に、コマンドの出力の文字列は入らない', () => {
  // agent status の出力にはメールアドレスと氏名が入る。判定の結果は帯、ペイン、モデルへの返答に出る
  const marker = 'MARKER-person@example.com'
  const r = lcg(13)
  for (let i = 0; i < 300; i++) {
    const probe = okProbe()
    const noisy = (stdout: string) => ({ kind: 'ran' as const, code: pick(r, [0, 1]), stdout, stderr: marker })
    probe.status = noisy(pick(r, [JSON.stringify({ isAuthenticated: r() < 0.5, userInfo: { email: marker } }), marker]))
    probe.models = noisy(pick(r, [`${MODELS}\n${marker}`, marker]))
    probe.help = noisy(pick(r, [`${AGENT_HELP}\n${marker}`, `${dropDefinition(AGENT_HELP, '--trust')}\n${marker}`]))
    expect(JSON.stringify(judge(probe, 1))).not.toContain('MARKER')
  }
})

const OK: GeminiHealth = { kind: 'ok', apiPercent: 1, onDemand: false, note: null, checkedAt: 0 }

function randomMonitorEvent(r: () => number): MonitorEvent {
  const roll = r()
  if (roll < 0.3) {
    const health = pick<GeminiHealth>(r, [
      OK,
      { kind: 'ok', apiPercent: 100 + r() * 50, onDemand: r() < 0.5, note: null, checkedAt: 0 },
      { kind: 'unusable', problem: 'logged-out', detail: 'd', checkedAt: 0 },
      { kind: 'unknown' },
    ])
    return { kind: 'checked', health }
  }
  if (roll < 0.7) return { kind: 'seat-failed', reason: `終了コード ${Math.floor(r() * 3)}`, at: Math.floor(r() * 1e6) }
  return { kind: 'seat-blocked', reason: 'blocked' }
}

test('監視の状態は、どの順の出来事でも、失敗の回数と最後の理由の不変条件を保つ', () => {
  for (let seed = 1; seed <= 40; seed++) {
    const r = lcg(seed)
    let m: Monitor = INITIAL_MONITOR
    for (let i = 0; i < 100; i++) {
      const before = m
      const event = randomMonitorEvent(r)
      m = step(m, event)
      expect(m.failures).toBeGreaterThanOrEqual(0)
      expect(m.lastFailure === null).toBe(m.failures === 0)
      if (event.kind !== 'checked') expect(m.failures).toBe(before.failures + 1)
      else if (before.health.kind === 'unusable' && before.health.problem === 'quota-exhausted') expect(m.failures).toBe(before.failures)
      else expect(m).toEqual({ ...before, health: event.health })
    }
  }
})

test('呼び出しの失敗で止まるのは、枠を使い切り従量課金も無いと分かっているときだけ', () => {
  const spent: GeminiHealth = { kind: 'ok', apiPercent: 104, onDemand: false, note: null, checkedAt: 0 }
  const failed = step({ ...INITIAL_MONITOR, health: spent }, { kind: 'seat-failed', reason: 'r', at: 7 })
  expect(failed.health).toEqual({ kind: 'unusable', problem: 'quota-exhausted', detail: '104%', checkedAt: 7 })
  expect(blocksSeat(failed.health, DEFAULT_MODEL)).toContain('API 枠')
  for (const health of [OK, { ...spent, onDemand: true }, { ...spent, apiPercent: 99 }, { kind: 'unknown' } as const]) {
    expect(step({ ...INITIAL_MONITOR, health }, { kind: 'seat-failed', reason: 'r', at: 7 }).health).toEqual(health)
  }
})

test('使い切りで止めた状態は、RECHECK_MS の間は枠を使い切ったままだという確認で解かず、枠が戻れば解く', () => {
  const blocked: Monitor = {
    health: { kind: 'unusable', problem: 'quota-exhausted', detail: '104%', checkedAt: 1000 },
    failures: 1,
    lastFailure: 'r',
  }
  const spent = (checkedAt: number): GeminiHealth => ({ kind: 'ok', apiPercent: 104, onDemand: false, note: null, checkedAt })
  expect(step(blocked, { kind: 'checked', health: spent(1000 + RECHECK_MS - 1) })).toEqual(blocked)
  expect(step(blocked, { kind: 'checked', health: spent(1000 + RECHECK_MS) }).health).toEqual(spent(1000 + RECHECK_MS))
  expect(step(blocked, { kind: 'checked', health: { ...OK, checkedAt: 1001 } }).health).toEqual({ ...OK, checkedAt: 1001 })
  const logged: GeminiHealth = { kind: 'unusable', problem: 'logged-out', detail: 'd', checkedAt: 1001 }
  expect(step(blocked, { kind: 'checked', health: logged }).health).toEqual(logged)
})

test('使えないと判定してから RECHECK_MS たつと、止める前に確かめ直す', () => {
  const logged: GeminiHealth = { kind: 'unusable', problem: 'logged-out', detail: 'd', checkedAt: 1000 }
  expect(needsRecheck(logged, 1000 + RECHECK_MS - 1)).toBe(false)
  expect(needsRecheck(logged, 1000 + RECHECK_MS)).toBe(true)
  expect(needsRecheck({ ...OK, checkedAt: 0 }, 1e9)).toBe(false)
  expect(needsRecheck({ kind: 'unknown' }, 1e9)).toBe(false)
})

test('呼び出しを止めるのは unusable のときだけで、モデルの欠けは同じモデルの呼び出しだけを止める', () => {
  expect(blocksSeat({ kind: 'unknown' }, DEFAULT_MODEL)).toBe(null)
  expect(blocksSeat(OK, DEFAULT_MODEL)).toBe(null)
  const logged: GeminiHealth = { kind: 'unusable', problem: 'logged-out', detail: 'd', checkedAt: 0 }
  expect(blocksSeat(logged, 'gemini-4-neon-high')).toContain('ログイン')
  const missing: GeminiHealth = { kind: 'unusable', problem: 'model-missing', detail: DEFAULT_MODEL, checkedAt: 0 }
  expect(blocksSeat(missing, DEFAULT_MODEL)).toContain(DEFAULT_MODEL)
  expect(blocksSeat(missing, 'gemini-4-neon-high')).toBe(null)
})

test('帯の 1 行は、状態ごとに確認中、ok と使用率、注意、使えない理由を出す', () => {
  const ok = (apiPercent: number | null, onDemand = false): GeminiHealth => ({ kind: 'ok', apiPercent, onDemand, note: null, checkedAt: 0 })
  expect(healthLine({ kind: 'unknown' })).toBe('gemini: 確認中')
  expect(healthLine(ok(1.2))).toBe('gemini: ok · API 1%')
  expect(healthLine(ok(null))).toBe('gemini: ok · API ?')
  expect(healthLine(ok(WARN_PERCENT + 5))).toBe(`gemini: ⚠ API ${WARN_PERCENT + 5}%`)
  expect(healthLine(ok(120))).toBe('gemini: ⚠ API 120%')
  expect(healthLine(ok(120, true))).toBe('gemini: ok · API 120% · 従量課金')
  const line = healthLine({ kind: 'unusable', problem: 'quota-exhausted', detail: '100%', checkedAt: 0 })
  expect(line).toBe('gemini: ✗ API 枠を使い切った')
  expect(healthTone(ok(1))).toBe('quiet')
  expect(healthTone(ok(WARN_PERCENT))).toBe('warn')
  expect(healthTone(ok(WARN_PERCENT, true))).toBe('quiet')
  expect(healthTone({ kind: 'unusable', problem: 'logged-out', detail: 'd', checkedAt: 0 })).toBe('bad')
})
