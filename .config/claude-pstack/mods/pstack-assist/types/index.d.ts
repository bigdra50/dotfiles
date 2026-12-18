// pstack-assist の契約。描画が読む値と、サブエージェントと Gemini の監視の型を置く。

/** サブエージェントを動かす仕組み。agent は Claude Code の Agent、cursor は mod の gemini_seat ツール */
export type SeatKind = 'agent' | 'cursor'

/**
 * サブエージェントの状態。許される遷移は running → completed | failed | stopped だけ。
 * 終わったサブエージェントに報告がもう一度来たとき（再開した run）は、その報告の状態で上書きする。
 */
export type SeatStatus = 'running' | 'completed' | 'failed' | 'stopped'

export type Seat = {
  /** agent は agentId、cursor は tool_use_id。Activity.seats の中で一意 */
  id: string
  kind: SeatKind
  /** 解決済みのモデル ID（claude-opus-5-5 など） */
  model: string
  /** Agent の description、または Gemini の呼び出しの種類 */
  description: string
  status: SeatStatus
  /** エポックからのミリ秒 */
  startedAt: number
  /** status が running のときだけ undefined */
  endedAt?: number
}

/**
 * セッションの pstack の進行。
 * 不変条件: seats の id は一意で、要素数は MAX_SEATS 以下。skills は重複がなく、要素数は MAX_SKILLS 以下。
 */
export type Activity = {
  /** メインの会話が最後に開いた playbook のファイル名（拡張子なし）。未選択なら null */
  playbook: string | null
  /** メインの会話が開いた、または起動した pstack のスキル名。古い順 */
  skills: string[]
  /** メインの会話が開いた原則（principle-*）のスキル名。古い順 */
  principles: string[]
  seats: Seat[]
}

/**
 * Gemini エージェントを動かせない理由。どれも、agent -p を起動しても失敗すると分かっているもの。
 * agent-missing: agent を起動できない。cli-changed: agent -p に要るフラグが無い。
 * logged-out: Cursor に未ログイン。model-missing: 指定のモデルがモデル一覧に無い。
 * quota-exhausted: API 枠を 100% 使い、従量課金も無効
 */
export type HealthProblem = 'agent-missing' | 'cli-changed' | 'logged-out' | 'model-missing' | 'quota-exhausted'

/**
 * Gemini エージェントを動かせるかの最後の確認結果。
 * unknown はまだ確かめていない状態。ok の apiPercent は API 枠の使用率（%）で、読めなかったときは null と note に理由。
 * checkedAt はエポックからのミリ秒
 */
export type GeminiHealth =
  | { kind: 'unknown' }
  | { kind: 'ok'; apiPercent: number | null; onDemand: boolean; note: string | null; checkedAt: number }
  | { kind: 'unusable'; problem: HealthProblem; detail: string; checkedAt: number }

/**
 * Gemini エージェントの監視。failures は gemini_seat が失敗または拒否した回数（0 以上）。
 * lastFailure は最後の失敗の理由で、failures が 0 のときだけ null
 */
export type Monitor = {
  health: GeminiHealth
  failures: number
  lastFailure: string | null
}

/** 使い方のペインで開いているページ */
export type GuidePage = 'flow' | 'ask' | 'skills' | 'status'

declare module 'claude-code' {
  interface PluginState {
    'pstack-assist': { activity: Shaped<Activity>; monitor: Shaped<Monitor>; page: Shaped<GuidePage> }
  }
}
