// 日本語の返答を保つ Stop hook の性質。ここで on に置くフックはエンジンの代わりになる。
import type { On } from 'claude-code'
import { expect, test } from 'claude-code/testing'

import { JA_REPLY_ARGV } from './ja-reply'

type Child = { stdout: string; exitCode?: number } | 'fail'

/** 偽の python3 と、hook の下にある設定の Stop hook を置く */
function engine(on: On, child: Child) {
  const runs: { argv: readonly string[]; stdin?: string }[] = []
  let beneath = 0
  on('process.run', (_, e) => {
    runs.push({ argv: e.argv, stdin: e.init?.stdin })
    if (child === 'fail') return { deny: 'spawn sh ENOENT' }
    const { stdout, exitCode = 0 } = child
    return { value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('classic.Stop', () => {
    beneath++
    return {}
  })
  return { runs, beneath: () => beneath }
}

const STOP = { stop_hook_active: false, last_assistant_message: 'Done. The file was updated as requested.' }
const BLOCK = JSON.stringify({ decision: 'block', reason: 'このターンの返答に、日本語で書かれていない段落がある' })

test('ja-reply-stop.py が block を返したら、その理由で返答を書き直させる', async ($, on) => {
  engine(on, { stdout: `${BLOCK}\n` })
  const result = await $.classic.Stop(STOP)
  expect(result.block).toBe('このターンの返答に、日本語で書かれていない段落がある')
})

test('ja-reply-stop.py へ、判定に使う入力を標準入力で渡す', async ($, on) => {
  const seen = engine(on, { stdout: '' })
  await $.classic.Stop({ ...STOP, transcript_path: '/t/s1.jsonl' })
  expect(seen.runs).toHaveLength(1)
  expect(seen.runs[0]?.argv).toEqual([...JA_REPLY_ARGV])
  const input = JSON.parse(seen.runs[0]?.stdin ?? '{}')
  expect(input.transcript_path).toBe('/t/s1.jsonl')
  expect(input.stop_hook_active).toBe(false)
  expect(input.last_assistant_message).toBe(STOP.last_assistant_message)
})

test('ja-reply-stop.py が何も出さなければ、止めずに下の hook へ渡す', async ($, on) => {
  const seen = engine(on, { stdout: '' })
  const result = await $.classic.Stop(STOP)
  expect(result.block).toBeUndefined()
  expect(seen.beneath()).toBe(1)
})

for (const [name, child] of [
  ['起動できない', 'fail'],
  ['0 以外で終わった', { stdout: BLOCK, exitCode: 1 }],
  ['JSON ではない行を出した', { stdout: 'Traceback (most recent call last):' }],
  ['block 以外の判定を出した', { stdout: JSON.stringify({ decision: 'approve', reason: 'x' }) }],
] as const) {
  test(`ja-reply-stop.py が${name}ときは、返答を止めない`, async ($, on) => {
    const seen = engine(on, child)
    const result = await $.classic.Stop(STOP)
    expect(result.block).toBeUndefined()
    expect(seen.beneath()).toBe(1)
  })
}
