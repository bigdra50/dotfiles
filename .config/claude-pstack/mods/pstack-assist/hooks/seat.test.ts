// gemini_seat の入力の検査、argv、結果の性質。
import { expect, test } from 'claude-code/testing'

import { DEFAULT_MODEL, FALLBACK_NOTE, parseSeatInput, seatArgv, seatResult } from './seat'

// 決定的な擬似乱数（線形合同法）。同じ seed なら同じ列になる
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

function word(r: () => number, alphabet: string, min: number, max: number): string {
  const n = min + Math.floor(r() * (max - min + 1))
  let out = ''
  for (let i = 0; i < n; i++) out += alphabet[Math.floor(r() * alphabet.length)]
  return out
}

const SLUG = 'abcdefghijklmnopqrstuvwxyz0123456789.-'

function validInput(r: () => number): Record<string, unknown> {
  const input: Record<string, unknown> = {
    brief: `${word(r, 'abc xyz\n', 0, 20)}x`,
    workspace: `/${word(r, 'abcdef/_-', 0, 30)}`,
    access: pick(r, ['read', 'write'] as const),
  }
  if (r() < 0.5) input.model = `gemini-${word(r, 'a0', 1, 1)}${word(r, SLUG, 0, 20)}`
  return input
}

test('有効な入力はすべて受け付け、model を省くと既定のモデルになる', () => {
  const r = lcg(1)
  for (let i = 0; i < 500; i++) {
    const input = validInput(r)
    const parsed = parseSeatInput(input)
    expect(parsed.ok).toBe(true)
    if (!parsed.ok) continue
    expect(parsed.value.brief).toBe(input.brief)
    expect(parsed.value.workspace).toBe(input.workspace)
    expect(parsed.value.access).toBe(input.access)
    expect(parsed.value.model).toBe(input.model ?? DEFAULT_MODEL)
  }
})

test('定義域の外の入力は理由つきで拒む', () => {
  const r = lcg(2)
  const breakers: ((x: Record<string, unknown>) => void)[] = [
    x => (x.brief = ''),
    x => (x.brief = ' \n\t'),
    x => (x.brief = 42),
    x => delete x.brief,
    x => (x.workspace = 'relative/path'),
    x => (x.workspace = ''),
    x => (x.workspace = '/a\u0000b'),
    x => delete x.workspace,
    x => (x.access = 'admin'),
    x => delete x.access,
    x => (x.model = 'claude-opus-5-5'),
    x => (x.model = 'gemini-'),
    x => (x.model = 'gemini-4 --force'),
    x => (x.model = 7),
  ]
  for (let i = 0; i < 500; i++) {
    const input = validInput(r)
    pick(r, breakers)(input)
    const parsed = parseSeatInput(input)
    expect(parsed.ok).toBe(false)
    if (!parsed.ok) expect(parsed.reason.length).toBeGreaterThan(0)
  }
  for (const bad of [null, undefined, 'x', 3, []]) expect(parseSeatInput(bad).ok).toBe(false)
})

test('argv は読むだけの役割で --mode ask、書き込む役割で --force を 1 つだけ持ち、指示を含まない', () => {
  const r = lcg(3)
  for (let i = 0; i < 500; i++) {
    const parsed = parseSeatInput(validInput(r))
    if (!parsed.ok) throw new Error(parsed.reason)
    const req = parsed.value
    const argv = seatArgv('/bin/agent', req)
    expect(argv[0]).toBe('/bin/agent')
    expect(argv.slice(1, 5)).toEqual(['-p', '--trust', '--output-format', 'text'])
    expect(argv[argv.indexOf('--model') + 1]).toBe(req.model)
    expect(argv[argv.indexOf('--workspace') + 1]).toBe(req.workspace)
    const forces = argv.filter(a => a === '--force').length
    const asks = argv.filter((a, j) => a === '--mode' && argv[j + 1] === 'ask').length
    expect(forces).toBe(req.access === 'write' ? 1 : 0)
    expect(asks).toBe(req.access === 'read' ? 1 : 0)
    expect(argv).not.toContain(req.brief)
  }
})

test('終了コード 0 で返答があれば返答を返し、それ以外は切り替えの指示つきのエラーにする', () => {
  expect(seatResult({ code: 0, signal: null, stdout: '\n  答え\n', stderr: '' })).toEqual({
    isError: false,
    text: '答え',
  })
  const failures = [
    { code: 1, signal: null, stdout: '', stderr: 'Error: model not found' },
    { code: 0, signal: null, stdout: '  \n', stderr: '' },
    { code: null, signal: 'SIGKILL', stdout: 'partial', stderr: '' },
  ]
  for (const failure of failures) {
    const out = seatResult(failure)
    expect(out.isError).toBe(true)
    expect(out.text).toContain(FALLBACK_NOTE)
  }
  expect(seatResult(failures[0]!).text).toContain('model not found')
})

test('エラーに載せる stderr は末尾の 2000 字までにする', () => {
  const out = seatResult({ code: 2, signal: null, stdout: '', stderr: `${'x'.repeat(5000)}END` })
  expect(out.isError).toBe(true)
  expect(out.text).toContain('END')
  expect(out.text.length).toBeLessThan(2000 + FALLBACK_NOTE.length + 200)
})
