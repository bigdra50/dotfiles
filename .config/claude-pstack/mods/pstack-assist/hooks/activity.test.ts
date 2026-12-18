// pstack の進行（playbook、スキル、サブエージェント）の状態遷移と表示の性質。
import { expect, test } from 'claude-code/testing'

import type { Activity } from '../types'
import {
  EMPTY,
  MAX_SEATS,
  MAX_SKILLS,
  bandLines,
  familyOf,
  formatElapsed,
  pstackFileOf,
  pstackFilesIn,
  reduce,
  titleOf,
  type ActivityEvent,
} from './activity'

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

const ROOTS = [
  '/Users/u/.claude/plugins/cache/cursor-plugins/pstack/0.15.50',
  '/Users/u/.config/claude-pstack/apm_modules/cursor/plugins/harness/pstack/claude-code',
]
const NAMES = ['feature', 'bug-fix', 'arena', 'tdd', 'interrogate', 'swarm', 'x1', 'a-b-c']

function randomEvent(r: () => number, ids: string[]): ActivityEvent {
  const roll = r()
  if (roll < 0.25) {
    const root = pick(r, ROOTS)
    const name = pick(r, NAMES)
    const path = pick(r, [
      `${root}/skills/poteto-mode/playbooks/${name}.md`,
      `${root}/skills/${name}/SKILL.md`,
      `${root}/skills/principle-${name}/SKILL.md`,
      `${root}/skills/poteto-mode/worker.md`,
      `/repo/src/${name}.ts`,
    ])
    return { kind: 'read', path }
  }
  if (roll < 0.4) return { kind: 'skill', name: pick(r, NAMES) }
  if (roll < 0.7) {
    const id = `a${Math.floor(r() * 40)}`
    ids.push(id)
    return {
      kind: 'spawned',
      seat: {
        id,
        kind: pick(r, ['agent', 'cursor'] as const),
        model: pick(r, ['claude-opus-5-5', 'claude-fable-5-2', 'gemini-4-neon-xhigh']),
        description: 'd',
        startedAt: Math.floor(r() * 1e6),
      },
    }
  }
  return {
    kind: 'ended',
    id: ids.length > 0 && r() < 0.8 ? pick(r, ids) : 'unknown',
    status: pick(r, ['completed', 'failed', 'stopped'] as const),
    at: Math.floor(r() * 1e6) + 1e6,
  }
}

function checkInvariants(a: Activity): void {
  const ids = a.seats.map(s => s.id)
  expect(new Set(ids).size).toBe(ids.length)
  expect(a.seats.length).toBeLessThanOrEqual(MAX_SEATS)
  expect(new Set(a.skills).size).toBe(a.skills.length)
  expect(a.skills.length).toBeLessThanOrEqual(MAX_SKILLS)
  expect(new Set(a.principles).size).toBe(a.principles.length)
  expect(a.principles.length).toBeLessThanOrEqual(MAX_SKILLS)
  for (const seat of a.seats) expect(seat.status === 'running').toBe(seat.endedAt === undefined)
}

test('pstack のツリーの playbook、スキル、原則のファイルだけを見分ける', () => {
  for (const root of ROOTS) {
    for (const name of NAMES) {
      expect(pstackFileOf(`${root}/skills/poteto-mode/playbooks/${name}.md`)).toEqual({
        kind: 'playbook',
        name,
      })
      expect(pstackFileOf(`${root}/skills/${name}/SKILL.md`)).toEqual({ kind: 'skill', name })
      expect(pstackFileOf(`${root}/skills/principle-${name}/SKILL.md`)).toEqual({
        kind: 'principle',
        name: `principle-${name}`,
      })
    }
    expect(pstackFileOf(`${root}/skills/poteto-mode/worker.md`)).toBe(null)
    expect(pstackFileOf(`${root}/docs/harness/claude-code.md`)).toBe(null)
  }
  expect(pstackFileOf('/repo/skills/tdd/SKILL.md')).toBe(null)
  expect(pstackFileOf('/repo/playbooks/feature.md')).toBe(null)
})

test('どの順の出来事でも不変条件を保つ', () => {
  for (let seed = 1; seed <= 50; seed++) {
    const r = lcg(seed)
    const ids: string[] = []
    let a = EMPTY
    for (let i = 0; i < 200; i++) {
      a = reduce(a, randomEvent(r, ids))
      checkInvariants(a)
    }
  }
})

test('playbook を開くと playbook だけが変わる', () => {
  const r = lcg(7)
  const ids: string[] = []
  let a = EMPTY
  for (let i = 0; i < 100; i++) a = reduce(a, randomEvent(r, ids))
  const b = reduce(a, { kind: 'read', path: `${ROOTS[0]}/skills/poteto-mode/playbooks/perf-issue.md` })
  expect(b).toEqual({ ...a, playbook: 'perf-issue' })
})

test('スキルは最後に使ったものが末尾に来て、重複しない', () => {
  let a = EMPTY
  for (const name of ['arena', 'tdd', 'arena']) a = reduce(a, { kind: 'skill', name })
  expect(a.skills).toEqual(['tdd', 'arena'])
  a = reduce(a, { kind: 'read', path: `${ROOTS[1]}/skills/tdd/SKILL.md` })
  expect(a.skills).toEqual(['arena', 'tdd'])
})

test('終わりの報告は、そのサブエージェントの状態と終了時刻だけを変え、知らない id では何も変えない', () => {
  const r = lcg(11)
  for (let i = 0; i < 300; i++) {
    const ids: string[] = []
    let a = EMPTY
    for (let j = 0; j < 30; j++) a = reduce(a, randomEvent(r, ids))
    const target = a.seats.length > 0 ? pick(r, a.seats) : null
    const status = pick(r, ['completed', 'failed', 'stopped'] as const)
    if (target === null) continue
    const b = reduce(a, { kind: 'ended', id: target.id, status, at: 5e6 })
    for (const seat of b.seats) {
      const before = a.seats.find(s => s.id === seat.id)
      if (seat.id === target.id) expect(seat).toEqual({ ...target, status, endedAt: 5e6 })
      else expect(seat).toEqual(before)
    }
    expect(reduce(a, { kind: 'ended', id: 'nobody', status, at: 1 })).toEqual(a)
  }
})

test('サブエージェントが上限を超えると古いものから落とす', () => {
  let a = EMPTY
  for (let i = 0; i < MAX_SEATS + 5; i++) {
    a = reduce(a, {
      kind: 'spawned',
      seat: { id: `s${i}`, kind: 'agent', model: 'claude-opus-5-5', description: '', startedAt: i },
    })
  }
  expect(a.seats.length).toBe(MAX_SEATS)
  expect(a.seats[0]?.id).toBe('s5')
  expect(a.seats.at(-1)?.id).toBe(`s${MAX_SEATS + 4}`)
})

test('経過時間は 60 秒未満を秒、60 分未満を分、それ以上を時と分で書く', () => {
  const cases: [number, string][] = [
    [-5, '0s'],
    [0, '0s'],
    [59_999, '59s'],
    [60_000, '1m'],
    [3_599_999, '59m'],
    [3_600_000, '1h00m'],
    [5_430_000, '1h30m'],
  ]
  for (const [ms, text] of cases) expect(formatElapsed(ms)).toBe(text)
})

test('モデル ID からファミリー名を取り、知らないものはそのまま返す', () => {
  expect(familyOf('claude-fable-5-2-high')).toBe('Fable')
  expect(familyOf('claude-opus-5-5[1m]')).toBe('Opus')
  expect(familyOf('claude-sonnet-5-5')).toBe('Sonnet')
  expect(familyOf('haiku')).toBe('Haiku')
  expect(familyOf('gemini-4-neon-xhigh')).toBe('Gemini')
  expect(familyOf('grok-5')).toBe('Grok')
  expect(familyOf('mystery-1')).toBe('mystery-1')
})

test('playbook の名前は先頭だけ大文字にし、ハイフンを空白にする', () => {
  expect(titleOf('bug-fix')).toBe('Bug fix')
  expect(titleOf('feature')).toBe('Feature')
})

test('帯の行は、内容が無い部分を null にし、サブエージェントは新しい 6 つまでを載せる', () => {
  expect(bandLines(EMPTY, 0)).toEqual({ context: null, seats: null })
  let a = reduce(EMPTY, { kind: 'read', path: `${ROOTS[0]}/skills/poteto-mode/playbooks/bug-fix.md` })
  a = reduce(a, { kind: 'skill', name: 'arena' })
  for (let i = 0; i < 8; i++) {
    a = reduce(a, {
      kind: 'spawned',
      seat: { id: `s${i}`, kind: 'agent', model: 'claude-opus-5-5', description: '', startedAt: 0 },
    })
  }
  a = reduce(a, { kind: 'ended', id: 's7', status: 'completed', at: 120_000 })
  const lines = bandLines(a, 300_000)
  expect(lines.context).toBe('playbook: Bug fix · skill: arena')
  expect(lines.seats?.split('  ').length).toBe(6)
  expect(lines.seats).toContain('Opus ✓ 2m')
  expect(lines.seats).toContain('Opus ● 5m')
})

test('シェルのコマンドに含まれる pstack のファイルを、引用符の有無によらず拾う', () => {
  const playbook = `${ROOTS[1]}/skills/poteto-mode/playbooks/bug-fix.md`
  const skill = `${ROOTS[0]}/skills/arena/SKILL.md`
  expect(pstackFilesIn(`cat '${playbook}' && sed -n 1,40p "${skill}"`)).toEqual([
    { kind: 'playbook', name: 'bug-fix' },
    { kind: 'skill', name: 'arena' },
  ])
  expect(pstackFilesIn(`head ${skill}; echo done`)).toEqual([{ kind: 'skill', name: 'arena' }])
  expect(pstackFilesIn('git status && cat /repo/README.md')).toEqual([])
})
