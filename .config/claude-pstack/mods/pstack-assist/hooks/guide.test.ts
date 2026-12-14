// 使い方のペインに載せるページとスキル一覧の性質。
import { expect, test } from 'claude-code/testing'

import { AUTO_MARK, OTHER_HEADING, PAGES, SKILL_SECTIONS, pageSections, type SkillCommand } from './guide'

function lcg(seed: number): () => number {
  let s = seed >>> 0
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

function skill(name: string): SkillCommand {
  return { name, description: `${name} の原文`, plugin: name.split(':')[0] }
}

const ENTRIES = SKILL_SECTIONS.flatMap(section => section.skills)
const KNOWN = ENTRIES.map(one => one.name)
const UNKNOWN = ['pstack:brand-new', 'my:brand-new']
const NOT_LISTED: SkillCommand[] = [
  skill('pstack:principle-prove-it-works'),
  { name: 'commit', description: 'c' },
  { name: 'other:how', description: 'o', plugin: 'other' },
]

// 「/pstack:how: 説明」の形の行から、スキルの名前を取る
function shown(commands: readonly SkillCommand[]): string[] {
  return pageSections('skills', commands).flatMap(section => section.items.map(item => /^\/(\S+):\s/.exec(item.text)?.[1] ?? `?${item.text}`))
}

test('読み込まれた pstack と my のスキルは、どの組み合わせでも漏れなく 1 回ずつ載る', () => {
  for (let seed = 1; seed <= 200; seed++) {
    const r = lcg(seed)
    const visible = [...KNOWN, ...UNKNOWN].filter(() => r() < 0.5)
    const commands = [...visible.map(skill), ...NOT_LISTED.filter(() => r() < 0.5)].sort(() => r() - 0.5)
    expect(shown(commands).sort()).toEqual([...visible].sort())
  }
})

test('説明を用意していないスキルは、その他に原文の説明で載る', () => {
  const sections = pageSections('skills', [skill('pstack:how'), skill('pstack:brand-new')])
  expect(sections.at(-1)).toMatchObject({ heading: OTHER_HEADING, items: [{ text: '/pstack:brand-new: pstack:brand-new の原文' }] })
  expect(pageSections('skills', [skill('pstack:how')]).some(section => section.heading === OTHER_HEADING)).toBe(false)
})

test('/pm が自動で使うスキルの行だけに、その印が付く', () => {
  const lines = pageSections('skills', KNOWN.map(skill)).flatMap(section => section.items.map(item => item.text))
  for (const one of ENTRIES) {
    const line = lines.find(text => text.startsWith(`/${one.name}: `))
    expect(line?.endsWith(AUTO_MARK)).toBe(one.isAuto)
  }
})

test('スキルが 1 つも無い見出しは出さない', () => {
  expect(pageSections('skills', [])).toEqual([])
  for (const name of KNOWN) expect(pageSections('skills', [skill(name)]).length).toBe(1)
})

test('ページの数字キーは 1 からの連番で、スキルのページ以外の文は読み込んだスキルに左右されない', () => {
  expect(PAGES.map(page => page.hotkey)).toEqual(PAGES.map((_, index) => String(index + 1)))
  for (const page of PAGES) {
    if (page.id === 'skills') continue
    expect(pageSections(page.id, []).length).toBeGreaterThan(0)
    expect(pageSections(page.id, KNOWN.map(skill))).toEqual(pageSections(page.id, []))
  }
})

test('頼み方のページは、playbook を 22 種類とも 1 回ずつ名前で載せる', () => {
  // poteto-mode/SKILL.md の一覧と同じ並び
  const playbooks = [
    'Investigation', 'Bug fix', 'Perf issue', 'Hillclimb', 'Runtime forensics', 'Trace forensics', 'Feature', 'Refactoring',
    'Prototype', 'Visual parity', 'Authoring a skill', 'Eval', 'Babysit', 'Shipping', 'Autonomous run', 'Autopilot-full',
    'Autopilot-stack', 'Session pickup', 'Pause safely', 'Multi-phase plan', 'Worktree cleanup', 'Opening a PR',
  ]
  const text = pageSections('ask', [])
    .flatMap(section => section.items.flatMap(item => [item.text, ...(item.notes ?? [])]))
    .join('\n')
  const shownNames = [...text.matchAll(/（([A-Z][A-Za-z -]+)）/g)].map(match => match[1])
  expect(shownNames.sort()).toEqual([...playbooks].sort())
})

test('頼み方のページは、まだ言葉にできないときの節から始まる', () => {
  const [first, second] = pageSections('ask', [])
  expect(first?.heading).toBe('まだ言葉にできないとき')
  expect(second?.heading).toBe('依頼に書くこと')
  const text = first?.items.map(item => item.text).join('\n') ?? ''
  for (const name of ['reframe', 'in-your-own-words', 'sharpen', 'poteto-help']) expect(text).toContain(`/pstack:${name}`)
})

test('スキルのページ以外の文に出てくるスキルは、どれも一覧にある', () => {
  for (const page of PAGES) {
    if (page.id === 'skills') continue
    const text = pageSections(page.id, [])
      .flatMap(section => [...section.items.flatMap(item => [item.text, ...(item.notes ?? [])]), section.closing ?? ''])
      .join('\n')
    for (const match of text.matchAll(/\/((?:pstack|my):[a-z-]+)/g)) expect(KNOWN).toContain(match[1])
  }
})
