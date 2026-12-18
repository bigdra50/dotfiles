// pstack の Gemini エージェントを Cursor の agent -p で動かすための、入力の検査、argv、結果の変換。

export const DEFAULT_MODEL = 'gemini-4-neon-xhigh'

// エラーに載せる stderr の末尾の長さ。Cursor の失敗理由は末尾に出るため
const STDERR_TAIL = 2000
// 指示は標準入力で渡す。極端に長い指示は親の会話の全文を渡している疑いが強いので拒む
const BRIEF_MAX = 100_000
const MODEL_PATTERN = /^gemini-[a-z0-9][a-z0-9.-]*$/

export const FALLBACK_NOTE =
  'Cursor で動かせなかった。model を省いた Agent で同じ役割を動かし、返答の 1 行でそう書く'

export type SeatAccess = 'read' | 'write'

export type SeatRequest = Readonly<{
  /** エージェントへの指示。空白だけではない */
  brief: string
  /** 作業ディレクトリ。絶対パス */
  workspace: string
  access: SeatAccess
  /** gemini- で始まる Cursor のスラッグ */
  model: string
}>

export type Parsed<T> = { ok: true; value: T } | { ok: false; reason: string }

export type SeatOutcome = Readonly<{
  code: number | null
  signal: string | null
  stdout: string
  stderr: string
}>

export type SeatReply = { isError: false; text: string } | { isError: true; text: string }

export const SEAT_INPUT_SCHEMA = {
  type: 'object',
  properties: {
    brief: {
      type: 'string',
      description: 'エージェントへの指示。タスク、読むファイルの絶対パス、出力先だけを書く。親の会話の全文は渡さない',
    },
    workspace: {
      type: 'string',
      description: '作業ディレクトリの絶対パス。書き込む役割では、その役割の worktree',
    },
    access: {
      type: 'string',
      enum: ['read', 'write'],
      description: 'read は読むだけの役割（cross-judge）、write は自分の worktree に書く役割（arena の runner、interrogate の reviewer）',
    },
    model: {
      type: 'string',
      description: `Cursor のモデルのスラッグ。省くと ${DEFAULT_MODEL}`,
    },
  },
  required: ['brief', 'workspace', 'access'],
  additionalProperties: false,
} as const

/** 入力を検査して SeatRequest にする。定義域の外は理由つきで拒む */
export function parseSeatInput(input: unknown): Parsed<SeatRequest> {
  if (typeof input !== 'object' || input === null || Array.isArray(input)) {
    return { ok: false, reason: '入力はオブジェクトにする' }
  }
  const { brief, workspace, access, model } = input as Record<string, unknown>
  if (typeof brief !== 'string' || brief.trim() === '') {
    return { ok: false, reason: 'brief にエージェントへの指示を書く' }
  }
  if (brief.length > BRIEF_MAX) {
    return { ok: false, reason: `brief は ${BRIEF_MAX} 字までにする。親の会話の全文は渡さない` }
  }
  if (typeof workspace !== 'string' || !workspace.startsWith('/') || workspace.includes('\u0000')) {
    return { ok: false, reason: 'workspace は絶対パスにする' }
  }
  if (access !== 'read' && access !== 'write') {
    return { ok: false, reason: 'access は read か write にする' }
  }
  if (model !== undefined && (typeof model !== 'string' || !MODEL_PATTERN.test(model))) {
    return { ok: false, reason: 'model は gemini- で始まる Cursor のスラッグにする' }
  }
  return { ok: true, value: { brief, workspace, access, model: model ?? DEFAULT_MODEL } }
}

/** agent -p の argv。指示は含めず、標準入力で渡す */
export function seatArgv(agent: string, request: SeatRequest): string[] {
  const access = request.access === 'write' ? ['--force'] : ['--mode', 'ask']
  return [
    agent,
    '-p',
    '--trust',
    '--output-format',
    'text',
    ...access,
    '--model',
    request.model,
    '--workspace',
    request.workspace,
  ]
}

/** 子の終わり方を、モデルが読む返答かエラーにする */
export function seatResult(outcome: SeatOutcome): SeatReply {
  const reply = outcome.stdout.trim()
  if (outcome.code === 0 && reply !== '') return { isError: false, text: reply }
  const how =
    outcome.code === null ? `signal ${outcome.signal ?? '不明'} で終了` : `終了コード ${outcome.code}`
  const why = outcome.code === 0 ? '返答が空だった' : outcome.stderr.trim().slice(-STDERR_TAIL)
  return { isError: true, text: `${FALLBACK_NOTE}\n${how}: ${why}` }
}
