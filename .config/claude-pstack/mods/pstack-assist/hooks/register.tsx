/* @jsxRuntime classic */
/* @jsx h */
/* @jsxFrag Fragment */
// pstack-assist: claude-pstack で pstack を使うときの補助。
// - Gemini エージェントを Cursor の agent -p で動かすツール（gemini_seat）と、その使い方をシステムプロンプトへ加える
// - Cursor のログイン、CLI、モデル、API 枠を確かめ、動かせないと分かっている間は agent -p を起動せずに Agent へ回す
// - 入力欄の上の帯に、playbook、使ったスキル、サブエージェントの状態、Gemini エージェントを動かせるかを出す
// - /pm で poteto-mode を始め、/pstack-help か ctrl+x b で使い方と、この session の進行をペインに出す

import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { GeminiHealth, GuidePage } from '../types'
import { EMPTY, bandLines, formatElapsed, pstackFileOf, pstackFilesIn, reduce, seatLabel, titleOf, type ActivityEvent } from './activity'
import { HELP_CHORD, PAGES, START_HINT, clip, pageSections, type GuideSection } from './guide'
import {
  INITIAL_MONITOR,
  blocksSeat,
  healthLine,
  healthTone,
  judge,
  needsRecheck,
  problemText,
  step,
  type HealthTone,
  type MonitorEvent,
} from './health'
import { registerJaReply } from './ja-reply'
import { gatherProbe } from './probe'
import { FALLBACK_NOTE, SEAT_INPUT_SCHEMA, parseSeatInput, seatArgv, seatResult } from './seat'

const TOOL_NAME = 'gemini_seat'
const TOOL = `mcp__pstack-assist__${TOOL_NAME}`
const PANE = 'pstack-help'
// 使い方のペインを開閉するボタンに、エンジンのキー割り当て app:cycleDiffBase（ctrl+x b）を結びつける。
// ボタンの hotkey は帯にフォーカスがあるときしか効かず、入力欄で押しても文字が入るだけなので使わない。
// この割り当ては差分の画面の外では使われていない。同じものを使う recap-plus は、claude-pstack では読み込まれない
const HELP_ACTION = 'app:cycleDiffBase'
// PATH から引く。claude-pstack は対話シェルから起動するので ~/.local/bin が入っている
const AGENT = 'agent'
// 動いているサブエージェントがある間だけ、経過時間を描き直す間隔
const REFRESH_MS = 10_000
// Gemini エージェントを動かせるかを確かめ直す間隔。1 回で agent を 3 回起動し、Cursor の API を 2 回呼ぶ
const CHECK_MS = 10 * 60_000
// エンジンが帯の右端に描く折りたたみの印の幅
const COLLAPSE_MARK_CELLS = 5
const DESCRIPTION_MAX = 90

// サブエージェントの項目が変わったら shape を上げる。リロードをまたいで残る古い値を捨てるため
const activity = atom({ plugin: 'pstack-assist', key: 'activity' } as const, EMPTY, {
  shape: 'activity-1',
})
// /clear では消さない。Cursor の状態は会話と関係なく続くため
const monitor = atom({ plugin: 'pstack-assist', key: 'monitor' } as const, INITIAL_MONITOR, {
  shape: 'monitor-1',
})

// 開き直しても、最後に見ていたページを出す
const page = atom({ plugin: 'pstack-assist', key: 'page' } as const, 'flow' as GuidePage, { shape: 'page-1' })

const TONE_COLOR: Record<HealthTone, string | undefined> = { quiet: undefined, warn: 'yellow', bad: 'red' }

const GEMINI_RULE = `# pstack の Gemini エージェント

pstack の Claude Code アダプターは、\`gemini-*\` のスラッグを「\`model\` を省き、セッションのモデルで動かす」と変換する。
このセッションでは、その行だけを次のとおり置き換える。
ほかの変換はアダプターのとおりにする。

- \`gemini-*\` を割り当てられた役割（arena の runner と cross-judge、interrogate の reviewer）は、\`Agent\` ではなく \`${TOOL}\` で動かす
- \`brief\` には、タスク、読むファイルの絶対パス、出力先だけを書く。親の会話の全文は渡さない。子に pstack や poteto-mode を始めさせない
- \`access\` は、読むだけの役割（cross-judge）を \`read\` にする。自分の worktree に書く役割（arena の runner、interrogate の reviewer）は \`write\` にし、\`workspace\` をその worktree にする
- ほかの役割の \`Agent\`（\`run_in_background: true\`）と同じメッセージで呼んでよい
- ツールの返答を、その役割の結果として扱う
- ツールがエラーを返したときは、アダプターのとおり \`model\` を省いた \`Agent\` でその役割を動かす。返答の 1 行でそう書く`

const TOOL_DESCRIPTION =
  'pstack で gemini-* を割り当てられた役割（arena の runner と cross-judge、interrogate の reviewer）を Cursor の agent -p で動かし、' +
  '最後の返答を返す。エラーが返ったら、model を省いた Agent で同じ役割を動かす'

// 進行の記録は表示のためだけにある。失敗しても、観察しているツール呼び出しやエージェントの結果を変えない
async function record($: EngineInterface, event: ActivityEvent): Promise<void> {
  try {
    await update($, activity, current => reduce(current, event))
  } catch (error) {
    $.ui.log(`pstack-assist: 進行を記録できなかった: ${String(error)}`, { to: 'debug' })
  }
}

// スキルの名前が pstack のものなら、pstack: を除いた名前を返す
function pstackSkillOf(skill: string, pluginName: string | undefined): string | null {
  if (skill.startsWith('pstack:')) return skill.slice('pstack:'.length)
  return pluginName === 'pstack' ? skill : null
}

async function recordMonitor($: EngineInterface, event: MonitorEvent): Promise<void> {
  try {
    await update($, monitor, current => step(current, event))
  } catch (error) {
    $.ui.log(`pstack-assist: 監視の状態を書けなかった: ${String(error)}`, { to: 'debug' })
  }
}

// 確かめている最中の呼び出しは同じ結果を待つ。arena は Gemini エージェントを並べて呼び、10 分ごとの確認とも重なる
let checking: Promise<GeminiHealth> | null = null

function checkGemini($: EngineInterface): Promise<GeminiHealth> {
  checking ??= (async () => {
    try {
      const health = judge(await gatherProbe($, AGENT), await $.clock.now())
      await recordMonitor($, { kind: 'checked', health })
      return health
    } catch (error) {
      $.ui.log(`pstack-assist: Gemini エージェントを確かめられなかった: ${String(error)}`, { to: 'debug' })
      return (await read($, monitor).catch(() => INITIAL_MONITOR)).health
    } finally {
      checking = null
    }
  })()
  return checking
}

async function showPage($: EngineInterface, id: GuidePage): Promise<void> {
  await update($, page, () => id)
  // 前のページのスクロール位置を引き継がない。戻せなくてもページは切り替わっているので、失敗は捨てる。
  // claude plugin test は ui.scroll に答えられず、必ずここで失敗する
  await $.ui.scroll({ in: PANE, to: 'start' }).catch(() => undefined)
}

async function toggleHelp($: EngineInterface): Promise<void> {
  const shown = (await $.ui.panes()).some(one => one.id === PANE && one.isShown)
  if (shown) await $.ui.close({ id: PANE })
  else await $.ui.open({ id: PANE, title: 'pstack' })
}

export const register: Register = on => {
  registerJaReply(on)
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    await $.tool.register({
      name: TOOL_NAME,
      title: 'Gemini seat',
      description: TOOL_DESCRIPTION,
      inputSchema: SEAT_INPUT_SCHEMA,
      isDeferred: false,
      isConcurrencySafe: true,
      runsCode: true,
    })
    await $.command.register({ name: 'pm', description: 'pstack の poteto-mode を始める', argumentHint: '<ゴールと確かめ方>' })
    await $.command.register({ name: 'pstack-help', description: 'pstack の使い方と、この session の進行をペインに出す（もう一度で閉じる）', immediate: true })
    $.clock.every(REFRESH_MS, () => {
      void read($, activity).then(current => {
        if (current.seats.some(seat => seat.status === 'running')) $.ui.invalidate('ui.render')
      })
    })
    // 起動を待たせない
    $.clock.after(0, () => void checkGemini($))
    $.clock.every(CHECK_MS, () => void checkGemini($))
    return started
  })

  on('prompt.compose', async ($, e, next) => {
    const composed = await next(e)
    return {
      ...composed,
      sections: [...composed.sections, { id: 'pstack-assist-gemini-seat', text: GEMINI_RULE, scope: 'session' as const }],
    }
  })

  on('tool.run', { tool: 'mcp__pstack-assist__gemini_seat' }, async ($, e, next) => {
    const fields = e as unknown as Record<string, unknown>
    const parsed = parseSeatInput({
      brief: fields.brief,
      workspace: fields.workspace,
      access: fields.access,
      ...(fields.model === undefined ? {} : { model: fields.model }),
    })
    if (!parsed.ok) return { deny: parsed.reason }
    const request = parsed.value

    const known = (await read($, monitor)).health
    const health = needsRecheck(known, await $.clock.now()) ? await checkGemini($) : known
    const blocked = blocksSeat(health, request.model)
    if (blocked !== null) {
      await recordMonitor($, { kind: 'seat-blocked', reason: blocked })
      return { deny: `${FALLBACK_NOTE}\n${blocked}` }
    }

    const id = e.tool_use_id === undefined || e.tool_use_id === '' ? `seat-${await $.clock.now()}` : e.tool_use_id
    await record($, {
      kind: 'spawned',
      seat: { id, kind: 'cursor', model: request.model, description: `Gemini（${request.access}）`, startedAt: await $.clock.now() },
    })

    let stdout = ''
    let stderr = ''
    let end: { code: number | null; signal: string | null } = { code: null, signal: null }
    try {
      const child = $.process.spawn({ argv: seatArgv(AGENT, request), cwd: request.workspace, input: request.brief })
      for (;;) {
        const piece = await child.next()
        if (piece.done) {
          end = piece.value
          break
        }
        if (piece.value.stream === 'stdout') stdout += piece.value.text
        else stderr += piece.value.text
      }
    } catch (error) {
      stderr += `\n${String(error)}`
    }

    const reply = seatResult({ ...end, stdout, stderr })
    // 利用者の中断（Ctrl+C）では dispatch が中止され、エンジンが子を終わらせる。失敗と分けて記録する
    const status = next.signal.aborted ? 'stopped' : reply.isError ? 'failed' : 'completed'
    const at = await $.clock.now()
    await record($, { kind: 'ended', id, status, at })
    if (status === 'failed') {
      const how = end.code === null ? `signal ${end.signal ?? '不明'} で終了` : end.code === 0 ? '返答が空だった' : `終了コード ${end.code}`
      await recordMonitor($, { kind: 'seat-failed', reason: `${request.model} が失敗した（${how}）`, at })
      // 次の呼び出しを待たせずに、Cursor の側が変わっていないかを確かめ直す
      void checkGemini($)
    }
    if (reply.isError) return { deny: reply.text }
    return { result: reply.text, content: [{ type: 'text' as const, text: reply.text }] }
  })

  // サブエージェントは worker.md や SKILL.md を自分で読むので、メインの会話の読み込みだけを数える。
  // pstack と無関係なファイルでは状態を書かない
  on('tool.call', { tool: 'Read' }, async ($, e, next) => {
    const file = e.agentId === undefined ? pstackFileOf(e.file_path) : null
    if (file !== null) await record($, { kind: 'opened', file })
    return next(e)
  })

  // モデルは cat や sed でも playbook を読む
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const files = e.agentId === undefined ? pstackFilesIn(e.command) : []
    for (const file of files) await record($, { kind: 'opened', file })
    return next(e)
  })

  on('session.end', async ($, e, next) => {
    // /clear のあとは同じ session のまま会話が空になるので、前の進行を消す
    if (e.reason === 'clear') {
      try {
        await update($, activity, () => EMPTY)
      } catch (error) {
        $.ui.log(`pstack-assist: 進行を消せなかった: ${String(error)}`, { to: 'debug' })
      }
    }
    return next(e)
  })

  on('skill.prompt', async ($, e, next) => {
    const name = pstackSkillOf(e.skill, e.pluginName)
    if (name !== null) await record($, { kind: 'skill', name })
    return next(e)
  })

  on('agent.spawn', async ($, e, next) => {
    const started = await next(e)
    if (e.fork || started.deny !== undefined || started.agentId === undefined) return started
    await record($, {
      kind: 'spawned',
      seat: { id: started.agentId, kind: 'agent', model: started.model, description: e.description, startedAt: await $.clock.now() },
    })
    return started
  })

  on('agent.report', async ($, e, next) => {
    const reported = await next(e)
    await record($, { kind: 'ended', id: e.agentId, status: e.status, at: await $.clock.now() })
    return reported
  })

  on('command.run', { command: 'pm' }, async ($, e) => {
    const goal = e.args.trim()
    if (goal === '') return { text: `使い方: ${START_HINT}`, isTextDisplayOnly: true as const }
    // command.run のフックの中からは $.command.run を呼べない（このコマンドが握るターンを待ってしまう）。
    // タイマーでフックの外へ出し、セッションが空いてから poteto-mode を始める
    $.clock.after(0, () => {
      void $.command.run({ command: 'pstack:poteto-mode', args: goal }).catch((error: unknown) =>
        $.ui.toast(`poteto-mode を始められなかった: ${String(error)}`),
      )
    })
    // 起動した /pstack:poteto-mode の行が続けて出るので、このコマンド自身は何も出さない
    return {}
  })

  on('command.run', { command: 'pstack-help' }, async $ => {
    await toggleHelp($)
    return {}
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const current = await read($, activity)
    const now = await $.clock.now()
    const commands = await $.command.list().catch(() => [])
    const seats = current.seats.slice(-10)
    const watch = await read($, monitor)
    const { health } = watch
    // 折り返した行を、記号の下ではなく文の先頭にそろえる
    const marked = (indent: number, mark: string, text: string) => (
      <Box marginLeft={indent}>
        <Box flexShrink={0}>
          <Text>{mark}</Text>
        </Box>
        <Box flexShrink={1}>
          <Text wrap="wrap">{text}</Text>
        </Box>
      </Box>
    )
    const drawn = (section: GuideSection) => (
      <Box flexDirection="column" marginBottom={1}>
        <Text color="cyan">{section.heading}</Text>
        {section.items.map((item, index) => (
          <Box flexDirection="column">
            {marked(2, section.isNumbered ? `${index + 1}. ` : '- ', item.text)}
            {(item.notes ?? []).map(note => marked(5, '- ', note))}
          </Box>
        ))}
        {section.closing !== undefined && (
          <Box marginLeft={2}>
            <Text wrap="wrap">{section.closing}</Text>
          </Box>
        )}
      </Box>
    )

    const opened = await read($, page)
    const lead = PAGES.find(one => one.id === opened)?.lead
    const lines = bandLines(current, now)
    // 入力欄の上に出るペインは本文が 10 行ほどしか無いので、余白を省く
    const gap = e.props.placement === 'inline' ? 0 : 1

    return (
      <Box flexDirection="column">
        <Text wrap="truncate-end">{lines.context ?? `始め方: ${START_HINT}`}</Text>
        <Text color={TONE_COLOR[healthTone(health)]} dimColor={healthTone(health) === 'quiet'} wrap="truncate-end">
          {healthLine(health)}
        </Text>
        {lines.seats !== null && <Text wrap="truncate-end">{`agents: ${lines.seats}`}</Text>}
        <Box marginTop={gap} marginBottom={gap}>
          {PAGES.map(one => (
            <Box marginRight={3}>
              {one.id === opened ? (
                <Text color="cyan" inverse>{` ${one.label} `}</Text>
              ) : (
                <Button key={`page-${one.id}`} hotkey={one.hotkey} label={one.label} plain onPress={() => showPage($, one.id)} />
              )}
            </Box>
          ))}
        </Box>
        <Box flexDirection="column" overflowY="scroll">
          {lead !== undefined && (
            <Box marginBottom={1}>
              <Text wrap="wrap">{lead}</Text>
            </Box>
          )}
          {pageSections(opened, commands).map(drawn)}
          {opened === 'status' && (
            <Box flexDirection="column" marginBottom={1}>
              <Text color="cyan">Gemini エージェント</Text>
              <Text color={TONE_COLOR[healthTone(health)]}>{`  ${healthLine(health)}`}</Text>
              {health.kind === 'unusable' && (
                <Box marginLeft={4}>
                  <Text wrap="wrap">{problemText(health.problem, health.detail)}</Text>
                </Box>
              )}
              {health.kind === 'ok' && health.note !== null && (
                <Box marginLeft={4}>
                  <Text dimColor wrap="wrap">{`確かめられなかった: ${health.note}`}</Text>
                </Box>
              )}
              {health.kind !== 'unknown' && <Text dimColor>{`  最後の確認: ${formatElapsed(now - health.checkedAt)} 前`}</Text>}
              <Text>{`  Agent へ回した回数: ${watch.failures}`}</Text>
              {watch.lastFailure !== null && (
                <Box marginLeft={4}>
                  <Text dimColor wrap="wrap">{`最後: ${watch.lastFailure}`}</Text>
                </Box>
              )}
              <Box marginLeft={2}>
                <Button key="recheck" label="確かめ直す" plain onPress={() => void checkGemini($)} />
              </Box>
            </Box>
          )}
          {opened === 'status' && (
            <Box flexDirection="column" marginBottom={1}>
              <Text color="cyan">この session</Text>
              <Text>{`  playbook: ${current.playbook === null ? 'まだ選んでいない' : titleOf(current.playbook)}`}</Text>
              <Text wrap="wrap">{`  skill: ${current.skills.length === 0 ? 'なし' : current.skills.join(', ')}`}</Text>
              <Text wrap="wrap">{`  原則: ${current.principles.length === 0 ? 'なし' : current.principles.map(name => name.replace('principle-', '')).join(', ')}`}</Text>
              {seats.length === 0 && <Text>{'  agents: なし'}</Text>}
              {seats.map(seat => (
                <Text wrap="truncate-end">{`  ${seatLabel(seat, now)}  ${clip(seat.description, DESCRIPTION_MAX)}`}</Text>
              ))}
            </Box>
          )}
        </Box>
        <Box>
          <Button key="close" label={`閉じる（${HELP_CHORD}）`} action={HELP_ACTION} plain onPress={() => $.ui.close({ id: PANE })} />
          <Box marginLeft={3} flexShrink={1}>
            <Text dimColor wrap="truncate-end">
              ページ: クリック、または ctrl+x tab の後に数字
            </Text>
          </Box>
        </Box>
      </Box>
    )
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey) return next(e)
    // ペインに同じ内容が出ている間は、帯を出さない
    if ((await $.ui.panes()).some(one => one.id === PANE && one.isShown)) return next(e)
    const { Box, Text, Button } = $.ui.resolve(e)
    const lines = bandLines(await read($, activity), await $.clock.now())
    const { health } = await read($, monitor)
    const tone = healthTone(health)

    return (
      <Box flexDirection="column">
        <Box>
          <Box flexShrink={0}>
            <Text dimColor wrap="truncate-end">{'── pstack '}</Text>
          </Box>
          <Box flexGrow={1} flexShrink={1} height={1} overflow="hidden">
            <Text dimColor wrap="wrap">
              {'─'.repeat(e.props.bodyColumns)}
            </Text>
          </Box>
          <Box flexShrink={0} marginLeft={1}>
            <Text color={TONE_COLOR[tone]} dimColor={tone === 'quiet'} wrap="truncate-end">
              {healthLine(health)}
            </Text>
          </Box>
          <Box flexShrink={0} marginLeft={2} marginRight={COLLAPSE_MARK_CELLS}>
            <Button key="help" label={`使い方（${HELP_CHORD}）`} action={HELP_ACTION} plain dimColor onPress={() => toggleHelp($)} />
          </Box>
        </Box>
        {lines.context === null ? (
          <Text dimColor wrap="truncate-end">{`始め方: ${START_HINT}`}</Text>
        ) : (
          <Text wrap="truncate-end">{lines.context}</Text>
        )}
        {lines.seats !== null && <Text wrap="truncate-end">{`agents: ${lines.seats}`}</Text>}
      </Box>
    )
  })
}

