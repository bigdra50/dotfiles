// 使い方のペインに載せるページ。
// 文は pstack 0.15.50 の README、docs/guide、playbooks、各 SKILL.md の要約。
// 版によって手順やスキルが変わるので、apm.yml の pstack を上げたら見直す。
// Cursor にしか無い機能（Custom Mode、クラウドエージェント、Automations）の使い方は載せない

import type { GuidePage } from '../types'

export const START_HINT = '/pm <ゴールと、終わったと分かる確かめ方>'
export const HELP_CHORD = 'ctrl+x b'

export type GuideItem = { text: string; notes?: readonly string[] }
export type GuideSection = { heading: string; isNumbered: boolean; items: readonly GuideItem[]; closing?: string }

export const PAGES: readonly { id: GuidePage; hotkey: string; label: string; lead?: string }[] = [
  { id: 'flow', hotkey: '1', label: '流れ' },
  { id: 'ask', hotkey: '2', label: '頼み方' },
  {
    id: 'skills',
    hotkey: '3',
    label: 'スキル',
    lead: '（自動）は、/pm が必要なときに使う。自分で打つのは、それだけを使いたいとき',
  },
  { id: 'status', hotkey: '4', label: '状態と決まり' },
]

const FLOW: readonly GuideSection[] = [
  {
    heading: '全体の流れ',
    isNumbered: true,
    items: [
      { text: '/pm に、目的と、終わったと分かる確かめ方を書く（人）' },
      { text: '22 種類の playbook（作業の手順書）から、課題に合うものが選ばれる' },
      { text: '手順に沿って、スキルとサブエージェントが自動で使われる' },
      { text: '実物で確かめた証拠と一緒に、報告が返る' },
    ],
    closing: '人がするのは、頼む、途中で向きを直す、証拠を見て決める、の 3 つ',
  },
  {
    heading: '機能を追加するとき',
    isNumbered: true,
    items: [
      {
        text: '依頼する（人）',
        notes: ['目的、完了条件、変えてはいけないことを伝える', '例: 「--json を追加。テキスト出力は 1 バイトも変えない。両方確かめて」'],
      },
      { text: '既存コードを調べる', notes: ['変更が触れる範囲をたどる'] },
      {
        text: '設計する（architect）',
        notes: [
          '構造の違う 2 案を、型、シグネチャ、モジュール境界で書いて比べる',
          '大きい設計や異論のある設計は、複数の案を競わせる（arena）',
          '人の承認を待たず、実装へ進む。先に設計を見たいときは、依頼にそう書く',
        ],
      },
      {
        text: '実装する',
        notes: ['別のエージェントに任せ、依頼した側がレビューする', '同じ回避策が繰り返し要るなら、継ぎ足さずに 3 に戻って設計し直す'],
      },
      { text: '実物で確かめる', notes: ['CLI なら実際のコマンド、UI なら動いているアプリで確認し、証拠を残す'] },
      { text: '小さなコミットに整え、PR を出す', notes: ['設計に異論が残るなら、その前に別のモデルに批判させる（interrogate）'] },
    ],
    closing: '途中で「動かせば分かる疑問」が出たら、人に聞かず、捨てる前提のプロトタイプで決める',
  },
  {
    heading: 'バグを直すとき',
    isNumbered: true,
    items: [
      { text: '再現する' },
      { text: '原因を絞り込む', notes: ['仮説を並べ、動かして得た証拠で 1 つになるまで消す'] },
      { text: '修正する', notes: ['証拠で必要だと分かった、最小の変更だけを入れる'] },
      { text: '1 と同じ手順で再確認する', notes: ['再現の確認は、修正より前のコミットに置く'] },
    ],
  },
]

const ASK: readonly GuideSection[] = [
  {
    heading: 'まだ言葉にできないとき',
    isNumbered: false,
    items: [
      {
        text: '呼び名が分からない: /pstack:reframe',
        notes: ['例: 「落ちてもやり直せて、2 回は実行されないようにしたい」'],
      },
      { text: '伝わったか不安: /pstack:in-your-own-words' },
      { text: '頼めるが、内容が浅い気がする: /pstack:sharpen' },
      { text: '見ないと決められない: 「/pm 案をいくつか試作して」' },
      { text: 'どれを使うか分からない: /pstack:poteto-help に状況を書く' },
    ],
    closing: '上の 3 つは言葉を整えるだけ。できた依頼文を /pm に渡す',
  },
  {
    heading: '依頼に書くこと',
    isNumbered: false,
    items: [
      {
        text: '書くのは、次の 5 つ。文は短くてよい',
        notes: [
          '目的: 「/pm CSV の書き出しで、最後の行が消える」',
          '知っていること: 「1 万行を超えると起きる」',
          '制約: 「先に再現してから直して」',
          '完了条件: 「全行が出たら完了」',
          '見たい証拠: 「前後の行数を見せて」',
        ],
      },
      {
        text: '書かないのは、やり方、使うスキルの順番、原因の推測',
        notes: ['推測を書くと、そこばかり調べる'],
      },
      { text: '続きは「続けて」だけでよい' },
      { text: '話題を変えるときは「/pm new task: …」と書く', notes: ['書かないと、前の作業の続きとして扱われる'] },
      { text: '小さく自明な修正は、/pm なしで頼む', notes: ['/pm は、サブエージェントの分だけトークンが増える'] },
    ],
  },
  {
    heading: '作る、直す（言い方で手順が変わる）',
    isNumbered: false,
    items: [
      { text: '「先に再現して」: バグを直す（Bug fix）' },
      { text: '「〜を追加。今の出力は変えない」: 機能を追加する（Feature）' },
      { text: '「動作は変えずに、構造だけ直して」: 整理する（Refactoring）' },
      { text: '「起動に 1.8 秒かかる。直して前後を見せて」: 速くする（Perf issue）' },
      { text: '「1 秒を切るまで続けて」: 変更と計測を繰り返す（Hillclimb）' },
      { text: '「見た目を変えずに移行して」: 画像の差を 0 にする（Visual parity）' },
      { text: '「このスキルを直して」: スキルを書く（Authoring a skill）' },
    ],
  },
  {
    heading: '調べる、決める',
    isNumbered: false,
    items: [
      { text: '「まだコードは変えないで」: 調査だけ（Investigation）' },
      { text: '「動作中の CPU が高い。原因だけ」: 動かして測る（Runtime forensics）' },
      { text: '「この trace の原因を調べて」: 記録を読み解く（Trace forensics）' },
      { text: '「案をいくつか試作して」: 捨てる前提で比べる（Prototype）' },
      { text: '「どちらのスキルが良いか評価して」: 条件を伏せて比べる（Eval）' },
      { text: '「この設計を計画にして」: 計画だけ作る（Multi-phase plan）' },
      { text: '「先に設計を見せて」: どの手順でも、実装の前で止まる' },
    ],
  },
  {
    heading: 'PR を仕上げる、片付ける',
    isNumbered: false,
    items: [
      { text: '「PR を開いて」: コミットを整え、証拠を付ける（Opening a PR）' },
      { text: '「CI が通るまで見張って」: マージはしない（Babysit）' },
      { text: '「スタックをマージして」: 1 件ずつ確かめて入れる（Shipping）' },
      { text: '「一覧を全自動で」: 各 PR をマージまで進める（Autopilot-full）' },
      { text: '「全自動で。マージはしない」: 確認済みで止まる（Autopilot-stack）' },
      { text: '「古い worktree を片付けて」: 使用中は残す（Worktree cleanup）' },
    ],
  },
  {
    heading: '席を離れるとき、戻ったとき',
    isNumbered: false,
    items: [
      {
        text: '離れる前に、止まらずに進める条件まで書く（Autonomous run）',
        notes: [
          '「/pm 席を離れる。<目的> を新しい worktree で進めて」',
          '「完了条件は <合否が決まる条件>。/loop で完了まで続けて」',
          '「コミット前に聞かなくてよい。判断の記録を残して」',
          '「行き詰まったら、止めて理由を書いて」',
          '「4 時間やって」のような時間は、完了条件にならない',
        ],
      },
      { text: '戻ったら /pstack:show-me-your-work で、見るべき点から読む' },
      { text: '「安全に中断して」: 再開用のメモを残す（Pause safely）' },
      { text: '「このブランチを引き継いで」: 続きから進める（Session pickup）' },
    ],
  },
  {
    heading: '途中で向きを直す',
    isNumbered: false,
    items: [
      { text: '目的を言い直す: 「頼んだのは再現だけ。修正はまだ」' },
      {
        text: '原則の名前で伝える。エージェントは、その規則をすでに読んでいる',
        notes: ['「prove it works で。ビルドの結果ではなく、実際の出力を見せて」', '「subtract before you add で。先に古い実装を消して」'],
      },
    ],
  },
]

const STATUS: readonly GuideSection[] = [
  {
    heading: 'このモードの決まり',
    isNumbered: false,
    items: [
      { text: 'モデルは pstack の既定のまま', notes: ['作業と判断は Opus、案の比較とレビューは Opus、Fable、Gemini の 3 つ'] },
      {
        text: 'Gemini エージェントは、Cursor の agent -p で動く',
        notes: ['動かせないときは、model を省いた Agent に切り替わる', '起動時と 10 分ごとに、ログイン、CLI、モデル、API 枠を確かめる'],
      },
      { text: 'docs、PR と Issue の本文、レポートは、出す前に yomiyasu で推敲する' },
      {
        text: 'PR、チャット、チケットへの投稿は、確認なしで進む',
        notes: [
          '先に見たいときは、/pm の指示に書く',
          '共有ブランチへの force-push、デプロイ、データの削除、顧客への連絡の前には止まる',
        ],
      },
    ],
  },
]

export type SkillCommand = { name: string; description: string; plugin?: string }
// isAuto は、README が「poteto-mode が代わりに使う」と挙げるものと、SKILL.md か playbook が手順の中で呼ぶもの。
// yomiyasu は system-prompt.md が呼ぶ。ketchup は autopilot-full も使うが、ふだんは自分で打つものなので付けない
export type SkillEntry = { name: string; what: string; isAuto: boolean }

const typed = (name: string, what: string): SkillEntry => ({ name, what, isAuto: false })
const auto = (name: string, what: string): SkillEntry => ({ name, what, isAuto: true })

export const SKILL_SECTIONS: readonly { heading: string; skills: readonly SkillEntry[] }[] = [
  {
    heading: '始める',
    skills: [
      typed('pstack:poteto-mode', '課題に合う手順を選んで進める。/pm と同じ'),
      typed('pstack:poteto-help', '使い方を質問する。作業は始めない'),
    ],
  },
  {
    heading: '頼む前に、依頼を整える',
    skills: [
      typed('pstack:in-your-own-words', '目的と問題を言い直させ、認識のずれを確かめる'),
      typed('pstack:sharpen', '依頼文を、範囲を広げずに深くする'),
      typed('pstack:reframe', '作りたいものを表す専門用語を教わり、依頼文を書き直す'),
    ],
  },
  {
    heading: '理解する',
    skills: [
      typed('pstack:how', '今のコードの仕組みを説明させる'),
      auto('pstack:why', 'なぜ今の形なのかを、コミットや PR からたどる'),
      typed('pstack:teach', '仕組みと理由を、図を使って理解できるまで説明させる'),
      typed('pstack:recall', '過去の会話と記録から、作業の現状をまとめさせる'),
    ],
  },
  {
    heading: '設計する、分担する',
    skills: [
      auto('pstack:architect', '構造の違う 2 案を比べ、型と境界を決める'),
      auto('pstack:arena', '同じ課題を複数のエージェントに解かせ、良い部分を合わせる'),
      auto('pstack:swarm', '別々の範囲を並行して進め、1 つの報告にまとめる'),
      auto('pstack:figure-it-out', '大きな作業や、合う手順が無い作業の進め方を設計する'),
    ],
  },
  {
    heading: '作る、整える',
    skills: [
      auto('pstack:tdd', '落ちるテストを先に書いて、バグを直す'),
      typed('pstack:typescript-best-practices', 'TypeScript の書き方の規則を読み込む'),
      auto('my:deslop', 'AI が書いたコードの無駄を取り除く'),
      auto('pstack:no-comments', '別のエージェントに不要なコメントを探させ、消す'),
      auto('my:yomiyasu', '日本語の文書を推敲する'),
      auto('pstack:technical-writing', '文書の構成を決める'),
      auto('pstack:unslop', '英語の文章から AI らしさを消す'),
    ],
  },
  {
    heading: '確かめる',
    skills: [
      auto('pstack:interrogate', '変更を壊させ、実行で裏付けた問題だけを報告させる'),
      typed('pstack:blast-radius', '小さな変更が、ほかの場所を壊さないかを調べる'),
      auto('pstack:benchmark-checklist', '計測した数値を信じてよいかを確かめる'),
      auto('my:control-cli', 'CLI や TUI を実際に操作する'),
      auto('my:control-ui', 'Web や Electron の画面を実際に操作する'),
    ],
  },
  {
    heading: '確かめる手段を、リポジトリに用意する',
    skills: [
      typed('pstack:create-verification-skill', 'アプリを動かして確かめる手順を作る。最初に作ると効果が大きい'),
      typed('pstack:maintain-verification-skill', 'その手順を、今のアプリに合わせて直す'),
      typed('pstack:create-formal-verification-skill', '競合や再試行などの性質を、TLA+ などで検証する手順を作る'),
      typed('pstack:maintain-formal-verification-skill', 'その検証を、変わったコードに合わせて直す'),
      typed('pstack:statechart', 'TLA+ のモデルや Lean の証明を検査し、図にする'),
    ],
  },
  {
    heading: '途中や後で、状況をつかむ',
    skills: [
      typed('pstack:bro', '直前の返答を、専門用語なしで言い直させる'),
      typed('pstack:ketchup', '前回の発言より後の変化と、自分の判断待ちをまとめさせる'),
      typed('pstack:ketchup-video', 'ketchup の内容を、字幕付きの短い動画にする'),
      auto('pstack:show-me-your-work', '判断の記録を残す。後で打つと、見るべき点をまとめる'),
    ],
  },
  {
    heading: '次に生かす',
    skills: [
      typed('pstack:reflect', '会話から学んだことを、既存のスキルの修正案にする'),
      typed('pstack:correct', '繰り返される間違いを、構造、型、lint で起こせなくする'),
      typed('pstack:automate-me', '自分の進め方を、専用のスキルにする'),
    ],
  },
  {
    heading: 'このモードでは制限がある',
    skills: [
      // claude-pstack は個人の設定を読まない。dotfiles の中だけは、~/.claude/rules のリンク先がプロジェクトの設定として読まれる
      typed('pstack:setup-pstack', 'モデルの割り当てを書き出す。dotfiles の外では読まれない'),
      typed('pstack:make-bot-ui', 'Cursor の Automations が要るので、動かない'),
    ],
  },
]

export const AUTO_MARK = '（自動）'
export const OTHER_HEADING = 'その他（説明は原文）'

const DESCRIPTION_MAX = 90

export function clip(text: string, max: number): string {
  const points = [...text.replace(/\s+/g, ' ').trim()]
  return points.length > max ? `${points.slice(0, max - 1).join('')}…` : points.join('')
}

// 読み込まれた pstack と my のスキルを、段階ごとに 1 回ずつ載せる。原則（principle-*）は自分で打つものではないので除く。
// 説明を用意していないものも落とさない。pstack を上げて増えたスキルに気づけるようにするため
function skillSections(commands: readonly SkillCommand[]): GuideSection[] {
  const loaded = new Map(
    commands
      .filter(one => (one.plugin === 'pstack' || one.plugin === 'my') && !one.name.includes('principle-'))
      .map(one => [one.name, one.description]),
  )
  const known = new Set(SKILL_SECTIONS.flatMap(section => section.skills.map(one => one.name)))
  const sections = SKILL_SECTIONS.map(section => ({
    heading: section.heading,
    isNumbered: false,
    items: section.skills
      .filter(one => loaded.has(one.name))
      .map(one => ({ text: `/${one.name}: ${one.what}${one.isAuto ? AUTO_MARK : ''}` })),
  }))
  const others = {
    heading: OTHER_HEADING,
    isNumbered: false,
    items: [...loaded].filter(([name]) => !known.has(name)).map(([name, what]) => ({ text: `/${name}: ${clip(what, DESCRIPTION_MAX)}` })),
  }
  return [...sections, others].filter(section => section.items.length > 0)
}

export function pageSections(page: GuidePage, commands: readonly SkillCommand[]): readonly GuideSection[] {
  switch (page) {
    case 'flow':
      return FLOW
    case 'ask':
      return ASK
    case 'skills':
      return skillSections(commands)
    case 'status':
      return STATUS
  }
}
