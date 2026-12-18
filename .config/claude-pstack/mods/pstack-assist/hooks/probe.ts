// Gemini エージェントを動かせるかの材料を集める境界。agent を実行し、キーチェーンのトークンで Cursor の利用量 API を読む。
// トークンはこの関数の中の変数と、利用量 API へのリクエストのヘッダーにだけ置く。状態、ログ、返答には出さない。

import type { EngineInterface } from 'claude-code'

import { parseUsage, type CommandOutcome, type Probe, type UsageOutcome } from './health'

// agent --list-models はサーバーに問い合わせる。普段は 2 秒ほどで終わる
const COMMAND_TIMEOUT_MS = 20_000
const FETCH_TIMEOUT_MS = 10_000
export const USAGE_API = 'https://api2.cursor.sh/aiserver.v1.DashboardService'
// Cursor CLI が macOS のキーチェーンに置くアクセストークン。refresh token は読まない
export const KEYCHAIN_ARGV = ['/usr/bin/security', 'find-generic-password', '-s', 'cursor-access-token', '-a', 'cursor-user', '-w'] as const
// $.process.run は、起動できないときと時間切れのときに reject する。起動できないときの文面だけを agent-missing にする
const NOT_STARTED = /ENOENT|not found|no such file|could not start|cannot start|failed to start/i

async function runAgent($: EngineInterface, argv: readonly string[]): Promise<CommandOutcome> {
  try {
    const { exitCode, stdout, stderr } = await $.process.run(argv, { timeoutMs: COMMAND_TIMEOUT_MS })
    return { kind: 'ran', code: exitCode, stdout, stderr }
  } catch (error) {
    const text = String(error)
    $.ui.log(`pstack-assist: ${argv.slice(0, 2).join(' ')} が失敗した: ${text}`, { to: 'debug' })
    return NOT_STARTED.test(text) ? { kind: 'missing' } : { kind: 'unfinished' }
  }
}

async function readToken($: EngineInterface): Promise<string | null> {
  try {
    const { exitCode, stdout } = await $.process.run(KEYCHAIN_ARGV, { timeoutMs: FETCH_TIMEOUT_MS })
    const token = stdout.trim()
    return exitCode === 0 && token !== '' ? token : null
  } catch {
    return null
  }
}

async function readUsage($: EngineInterface): Promise<UsageOutcome> {
  const token = await readToken($)
  if (token === null) return { kind: 'failed', reason: 'キーチェーンに Cursor のトークンが無い' }
  const post = (method: string) =>
    $.http.fetch(`${USAGE_API}/${method}`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', 'Connect-Protocol-Version': '1' },
      body: '{}',
      timeoutMs: FETCH_TIMEOUT_MS,
      // 転送先へ Authorization を持ち出さない
      redirect: 'manual',
    })
  try {
    const [usage, limit] = await Promise.all([post('GetCurrentPeriodUsage'), post('GetHardLimit')])
    if (!usage.ok) return { kind: 'failed', reason: `利用量を読めなかった（HTTP ${usage.status}）` }
    // 上限を読めないときは、従量課金が無いものとして扱う。止める側に倒れるのは、枠を使い切って呼び出しが失敗したときだけ
    const parsed = parseUsage(usage.text, limit.ok ? limit.text : '{}')
    return parsed.ok ? { kind: 'read', ...parsed.value } : { kind: 'failed', reason: parsed.reason }
  } catch {
    // reject の文面は載せない。URL やヘッダーの断片を含むことがある
    return { kind: 'failed', reason: '利用量の API に届かなかった' }
  }
}

/** 判定の材料を集める。どの段の失敗も Probe の値にし、reject しない */
export async function gatherProbe($: EngineInterface, agent: string): Promise<Probe> {
  const [help, status, models] = await Promise.all([
    runAgent($, [agent, '--help']),
    runAgent($, [agent, 'status', '--format', 'json']),
    runAgent($, [agent, '--list-models']),
  ])
  // agent status の API 呼び出しの後に読む。期限切れのトークンを CLI が更新するなら、その後の値を読める
  const usage = await readUsage($)
  return { help, status, models, usage }
}
