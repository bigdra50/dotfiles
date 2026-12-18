// pstack の進行（playbook、スキル、原則、サブエージェント）の状態遷移と、帯に載せる文字列。

import type { Activity, Seat, SeatKind } from '../types'

export const MAX_SEATS = 30
export const MAX_SKILLS = 20
// 帯に載せるサブエージェントの数。帯は 3 行に収める
const BAND_SEATS = 6

export const EMPTY: Activity = { playbook: null, skills: [], principles: [], seats: [] }

export type ActivityEvent =
  | { kind: 'read'; path: string }
  | { kind: 'opened'; file: PstackFile }
  | { kind: 'skill'; name: string }
  | {
      kind: 'spawned'
      seat: { id: string; kind: SeatKind; model: string; description: string; startedAt: number }
    }
  | { kind: 'ended'; id: string; status: 'completed' | 'failed' | 'stopped'; at: number }

export type PstackFile =
  | { kind: 'playbook'; name: string }
  | { kind: 'skill'; name: string }
  | { kind: 'principle'; name: string }

// marketplace の版（.../pstack/<版>/skills/...）と apm の固定（.../harness/pstack/claude-code/skills/...）の両方に合う
const PLAYBOOK = /\/pstack\/(?:[^/]+\/)*skills\/poteto-mode\/playbooks\/([a-z0-9-]+)\.md$/
const SKILL = /\/pstack\/(?:[^/]+\/)*skills\/([a-z0-9-]+)\/SKILL\.md$/

/** pstack のツリーの playbook、スキル、原則のファイルなら、その種類と名前を返す */
export function pstackFileOf(path: string): PstackFile | null {
  const playbook = PLAYBOOK.exec(path)
  if (playbook) return { kind: 'playbook', name: playbook[1] as string }
  const skill = SKILL.exec(path)
  if (!skill) return null
  const name = skill[1] as string
  return name.startsWith('principle-') ? { kind: 'principle', name } : { kind: 'skill', name }
}

// シェルのコマンドを空白、引用符、; & | で区切った語
const SHELL_WORD = /[^\s'";&|()<>]+/g

/** シェルのコマンドに含まれる pstack のファイルを、現れた順に返す */
export function pstackFilesIn(command: string): PstackFile[] {
  const files: PstackFile[] = []
  for (const word of command.match(SHELL_WORD) ?? []) {
    const file = pstackFileOf(word)
    if (file !== null) files.push(file)
  }
  return files
}

function touch(list: readonly string[], name: string): string[] {
  return [...list.filter(one => one !== name), name].slice(-MAX_SKILLS)
}

/** 出来事を 1 つ反映する。不変条件（id の一意、上限、running ⇔ endedAt なし）を保つ */
export function reduce(activity: Activity, event: ActivityEvent): Activity {
  switch (event.kind) {
    case 'read': {
      const file = pstackFileOf(event.path)
      return file === null ? activity : reduce(activity, { kind: 'opened', file })
    }
    case 'opened': {
      const { file } = event
      if (file.kind === 'playbook') return { ...activity, playbook: file.name }
      if (file.kind === 'principle') {
        return { ...activity, principles: touch(activity.principles, file.name) }
      }
      return { ...activity, skills: touch(activity.skills, file.name) }
    }
    case 'skill':
      return { ...activity, skills: touch(activity.skills, event.name) }
    case 'spawned': {
      const seat: Seat = { ...event.seat, status: 'running' }
      const others = activity.seats.filter(one => one.id !== seat.id)
      return { ...activity, seats: [...others, seat].slice(-MAX_SEATS) }
    }
    case 'ended': {
      if (!activity.seats.some(one => one.id === event.id)) return activity
      const seats = activity.seats.map(one =>
        one.id === event.id ? { ...one, status: event.status, endedAt: event.at } : one,
      )
      return { ...activity, seats }
    }
  }
}

/** 0 未満は 0 秒とみなす */
export function formatElapsed(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000))
  if (seconds < 60) return `${seconds}s`
  const minutes = Math.floor(seconds / 60)
  if (minutes < 60) return `${minutes}m`
  return `${Math.floor(minutes / 60)}h${String(minutes % 60).padStart(2, '0')}m`
}

const FAMILIES = ['fable', 'opus', 'sonnet', 'haiku', 'gemini', 'grok', 'composer', 'gpt'] as const

/** モデル ID のファミリー名。知らないものは ID をそのまま返す */
export function familyOf(model: string): string {
  const lower = model.toLowerCase()
  const family = FAMILIES.find(name => lower.includes(name))
  return family === undefined ? model : family[0]!.toUpperCase() + family.slice(1)
}

export function titleOf(kebab: string): string {
  const words = kebab.replaceAll('-', ' ')
  return words.charAt(0).toUpperCase() + words.slice(1)
}

const MARK: Record<Seat['status'], string> = {
  running: '●',
  completed: '✓',
  failed: '✗',
  stopped: '■',
}

export function seatLabel(seat: Seat, now: number): string {
  const elapsed = (seat.endedAt ?? now) - seat.startedAt
  return `${familyOf(seat.model)} ${MARK[seat.status]} ${formatElapsed(elapsed)}`
}

/** 帯の 2 行。内容が無い行は null */
export function bandLines(activity: Activity, now: number): { context: string | null; seats: string | null } {
  const parts: string[] = []
  if (activity.playbook !== null) parts.push(`playbook: ${titleOf(activity.playbook)}`)
  const skills = activity.skills.filter(name => name !== 'poteto-mode')
  if (skills.length > 0) parts.push(`skill: ${skills.slice(-3).join(', ')}`)
  const recent = activity.seats.slice(-BAND_SEATS)
  return {
    context: parts.length === 0 ? null : parts.join(' · '),
    seats: recent.length === 0 ? null : recent.map(seat => seatLabel(seat, now)).join('  '),
  }
}
