// 返答が日本語でなければ書き直させる Stop hook を、claude-pstack でも動かす。
// claude-pstack は個人の settings.json の hooks を読まないので、通常起動と同じスクリプトを mod から呼ぶ。
// 判定はスクリプトに任せ、ここでは書き写さない。閾値を 1 か所で保つため
import type { On } from 'claude-code'

// $.process.run はシェルを通さないので、~ を展開させるために sh を挟む
export const JA_REPLY_ARGV = [
  'sh',
  '-c',
  'command -v python3 >/dev/null 2>&1 && exec python3 "$HOME/.claude/hooks/ja-reply-stop.py"',
] as const

/** スクリプトの標準出力から、書き直させる理由を取り出す。block の判定でなければ null */
export function blockReason(stdout: string): string | null {
  const line = stdout.trim()
  if (line === '') return null
  try {
    const out: unknown = JSON.parse(line)
    if (typeof out !== 'object' || out === null) return null
    const { decision, reason } = out as { decision?: unknown; reason?: unknown }
    return decision === 'block' && typeof reason === 'string' ? reason : null
  } catch {
    return null
  }
}

export function registerJaReply(on: On): void {
  on('classic.Stop', async ($, e, next) => {
    // スクリプトが動かないときは返答を止めない。設定の Stop hook と同じフェイルオープン
    try {
      const ran = await $.process.run(JA_REPLY_ARGV, { stdin: JSON.stringify(e), timeoutMs: 10_000 })
      const reason = ran.exitCode === 0 ? blockReason(ran.stdout) : null
      if (reason !== null) return { block: reason }
    } catch {
      // 起動できない、時間切れ
    }
    return next(e)
  })
}
