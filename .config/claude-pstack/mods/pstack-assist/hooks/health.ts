// Gemini エージェントを動かせるかの判定と、監視の状態遷移。
// 材料は agent のヘルプ、ログインの状態、モデル一覧、API 枠の使用率。

import type { GeminiHealth, HealthProblem, Monitor } from '../types'
import { DEFAULT_MODEL, type Parsed } from './seat'

// seatArgv が使うフラグ。どれかがヘルプから消えたら、CLI が作り替えられたとみなす
export const REQUIRED_FLAGS = ['--print', '--output-format', '--mode', '--force', '--trust', '--workspace', '--model'] as const
// 帯で注意を出す API 枠の使用率（%）
export const WARN_PERCENT = 80
// 使えないと判定してからこの時間が過ぎたら、呼び出しを止める前に確かめ直す。agent login などで直ったあと、止めっぱなしにしないため
export const RECHECK_MS = 60_000

export const INITIAL_MONITOR: Monitor = { health: { kind: 'unknown' }, failures: 0, lastFailure: null }

/** agent の実行結果。missing は起動できなかった、unfinished は時間切れや中止で結果を得られなかった */
export type CommandOutcome =
  | { kind: 'ran'; code: number; stdout: string; stderr: string }
  | { kind: 'missing' }
  | { kind: 'unfinished' }

/** API 枠の読み取り結果。reason は固定の文と HTTP ステータスだけで作る（応答の本文やトークンを含めない） */
export type UsageOutcome =
  | { kind: 'read'; apiPercent: number; onDemand: boolean }
  | { kind: 'failed'; reason: string }

/** 判定の材料。help は agent --help、status は agent status --format json、models は agent --list-models */
export type Probe = {
  help: CommandOutcome
  status: CommandOutcome
  models: CommandOutcome
  usage: UsageOutcome
}

export type MonitorEvent =
  | { kind: 'checked'; health: GeminiHealth }
  /** agent -p を起動したが失敗した。利用者の中断と入力の誤りは含めない */
  | { kind: 'seat-failed'; reason: string; at: number }
  /** 判定にもとづき、agent -p を起動せずに拒んだ */
  | { kind: 'seat-blocked'; reason: string }

/** ヘルプのオプションの定義行に無い REQUIRED_FLAGS を返す。説明文の中の言及（with --print and など）は数えない */
export function missingFlags(help: string): string[] {
  return REQUIRED_FLAGS.filter(flag => !new RegExp(`^\\s*(?:-[A-Za-z], )?${flag}(?=[\\s=,]|$)`, 'm').test(help))
}

/** agent status --format json の isAuthenticated。読めなければ null */
export function parseAuth(stdout: string): boolean | null {
  try {
    const value: unknown = JSON.parse(stdout)
    if (typeof value !== 'object' || value === null) return null
    const auth = (value as { isAuthenticated?: unknown }).isAuthenticated
    return typeof auth === 'boolean' ? auth : null
  } catch {
    return null
  }
}

/** agent --list-models の行頭のスラッグが slug と完全に一致する行があるか */
export function modelListed(stdout: string, slug: string): boolean {
  return stdout.split('\n').some(line => line.trim().split(/\s/, 1)[0] === slug)
}

/**
 * GetCurrentPeriodUsage と GetHardLimit の応答から、API 枠の使用率と従量課金の有無を取る。
 * 従量課金は、noUsageBasedAllowed が true でなく、hardLimit が正のときだけ有効（Cursor CLI の /usage と同じ判定）
 */
export function parseUsage(currentPeriod: string, hardLimit: string): Parsed<{ apiPercent: number; onDemand: boolean }> {
  let usage: unknown
  let limit: unknown
  try {
    usage = JSON.parse(currentPeriod)
    limit = JSON.parse(hardLimit)
  } catch {
    return { ok: false, reason: '利用量の応答が JSON ではない' }
  }
  const apiPercent = (usage as { planUsage?: { apiPercentUsed?: unknown } } | null)?.planUsage?.apiPercentUsed
  if (typeof apiPercent !== 'number' || !Number.isFinite(apiPercent) || apiPercent < 0) {
    return { ok: false, reason: '利用量の応答に planUsage.apiPercentUsed が無い' }
  }
  const { noUsageBasedAllowed, hardLimit: dollars } = (limit ?? {}) as { noUsageBasedAllowed?: unknown; hardLimit?: unknown }
  const onDemand = noUsageBasedAllowed !== true && typeof dollars === 'number' && dollars > 0
  return { ok: true, value: { apiPercent, onDemand } }
}

function unusable(problem: HealthProblem, detail: string, checkedAt: number): GeminiHealth {
  return { kind: 'unusable', problem, detail, checkedAt }
}

/**
 * 材料から判定する。壊れた項目があれば、優先順（起動できない、CLI の変化、未ログイン、モデルの欠け）で最初の理由を返す。
 * 確かめられなかった項目では止めず、ok の note に理由を残す。
 * API 枠の使用率は止める理由にしない（枠を超えても動くことがある）。使い切りで止めるのは、呼び出しが実際に失敗したとき（step）
 */
export function judge(probe: Probe, now: number): GeminiHealth {
  const notes: string[] = []

  if (probe.help.kind === 'missing') return unusable('agent-missing', 'agent', now)
  if (probe.help.kind === 'ran') {
    const missing = missingFlags(`${probe.help.stdout}\n${probe.help.stderr}`)
    if (missing.length > 0) return unusable('cli-changed', missing.join(' '), now)
  } else {
    notes.push('agent --help が終わらなかった')
  }

  const auth = probe.status.kind === 'ran' ? parseAuth(probe.status.stdout) : null
  if (auth === false) return unusable('logged-out', 'isAuthenticated: false', now)
  if (auth === null) notes.push('ログインを確かめられなかった')

  if (probe.models.kind === 'ran' && probe.models.code === 0 && probe.models.stdout.trim() !== '') {
    if (!modelListed(probe.models.stdout, DEFAULT_MODEL)) return unusable('model-missing', DEFAULT_MODEL, now)
  } else {
    notes.push('モデル一覧を読めなかった')
  }

  if (probe.usage.kind === 'failed') notes.push(probe.usage.reason)
  const usage = probe.usage.kind === 'read' ? probe.usage : { apiPercent: null, onDemand: false }
  return {
    kind: 'ok',
    apiPercent: usage.apiPercent,
    onDemand: usage.onDemand,
    note: notes.length === 0 ? null : notes.join('、'),
    checkedAt: now,
  }
}

/** API 枠を 100% 以上使い、従量課金も無い */
function quotaSpent(health: GeminiHealth): health is Extract<GeminiHealth, { kind: 'ok' }> & { apiPercent: number } {
  return health.kind === 'ok' && health.apiPercent !== null && health.apiPercent >= 100 && !health.onDemand
}

/**
 * 監視の状態遷移。不変条件: failures は 0 以上で、lastFailure が null ⇔ failures が 0。
 * 呼び出しの失敗は、直前の判定が API 枠の使い切りを示していれば、使えない（quota-exhausted）へ移す。
 * その状態は RECHECK_MS の間、枠を使い切ったままだという確認では解かない（解けるのは枠が戻ったとき）
 */
export function step(monitor: Monitor, event: MonitorEvent): Monitor {
  switch (event.kind) {
    case 'checked': {
      const current = monitor.health
      const holds =
        current.kind === 'unusable' &&
        current.problem === 'quota-exhausted' &&
        quotaSpent(event.health) &&
        event.health.checkedAt - current.checkedAt < RECHECK_MS
      return holds ? monitor : { ...monitor, health: event.health }
    }
    case 'seat-blocked':
      return { ...monitor, failures: monitor.failures + 1, lastFailure: event.reason }
    case 'seat-failed': {
      const { health } = monitor
      return {
        health: quotaSpent(health) ? unusable('quota-exhausted', `${Math.floor(health.apiPercent)}%`, event.at) : health,
        failures: monitor.failures + 1,
        lastFailure: event.reason,
      }
    }
  }
}

/** 呼び出しを止める前に確かめ直すか。使えないと判定してから RECHECK_MS 以上たったときだけ */
export function needsRecheck(health: GeminiHealth, now: number): boolean {
  return health.kind === 'unusable' && now - health.checkedAt >= RECHECK_MS
}

const PROBLEM_LABEL: Record<HealthProblem, string> = {
  'agent-missing': 'agent を起動できない',
  'cli-changed': 'CLI が変わった',
  'logged-out': '未ログイン',
  'model-missing': 'モデルが無い',
  'quota-exhausted': 'API 枠を使い切った',
}

/** 使えない理由を、人とモデルが読む 1 文にする */
export function problemText(problem: HealthProblem, detail: string): string {
  switch (problem) {
    case 'agent-missing':
      return 'Cursor CLI（agent）を起動できない。PATH に agent があるかを確かめる'
    case 'cli-changed':
      return `agent のヘルプに、agent -p に要るフラグ（${detail}）が無い。CLI が作り替えられた可能性がある`
    case 'logged-out':
      return 'Cursor にログインしていない。agent login でログインする'
    case 'model-missing':
      return `${detail} が agent --list-models に無い`
    case 'quota-exhausted':
      return `Cursor の API 枠を使い切り（${detail}）、Gemini エージェントが失敗した。従量課金は無効`
  }
}

/** この呼び出しを止める理由。止めないなら null。モデルの欠けは、そのモデルを使う呼び出しだけを止める */
export function blocksSeat(health: GeminiHealth, model: string): string | null {
  if (health.kind !== 'unusable') return null
  if (health.problem === 'model-missing' && model !== health.detail) return null
  return problemText(health.problem, health.detail)
}

export type HealthTone = 'quiet' | 'warn' | 'bad'

/** 帯の色分け。使えないなら bad、枠が WARN_PERCENT 以上なら warn */
export function healthTone(health: GeminiHealth): HealthTone {
  if (health.kind === 'unusable') return 'bad'
  if (health.kind === 'ok' && health.apiPercent !== null && health.apiPercent >= WARN_PERCENT && !health.onDemand) {
    return 'warn'
  }
  return 'quiet'
}

/** 帯に出す 1 行 */
export function healthLine(health: GeminiHealth): string {
  switch (health.kind) {
    case 'unknown':
      return 'gemini: 確認中'
    case 'unusable':
      return `gemini: ✗ ${PROBLEM_LABEL[health.problem]}`
    case 'ok': {
      if (health.apiPercent === null) return 'gemini: ok · API ?'
      const percent = `API ${Math.floor(health.apiPercent)}%`
      if (health.onDemand && health.apiPercent >= 100) return `gemini: ok · ${percent} · 従量課金`
      if (healthTone(health) === 'warn') return `gemini: ⚠ ${percent}`
      return `gemini: ok · ${percent}`
    }
  }
}
