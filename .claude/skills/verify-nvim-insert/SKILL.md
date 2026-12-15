---
name: verify-nvim-insert
description: Neovim の挿入モードで、打ったキーと後から届く応答（補完、completionItem/resolve、signatureHelp、onTypeFormatting）がどんな順番で重なっても守る性質を、TLA+ のモデルと本物の nvim での再生で検査する。.config/nvim の補完の Enter と Tab、`;` の自動入力、入力中の整形を変えるとき、blink.cmp を更新するとき、「打った文字が消えた」「Enter が効かない」を調べるときに使う。
---

# verify-nvim-insert

```bash
mise run nvim:verify
```

約 25 秒で終わる。
次の 2 つを続けて実行し、想定と違う結果が 1 つでもあれば失敗する。

- `formal/check.sh`: モデル `formal/tla/InsertKeys.tla` を TLC で調べる。キー 5 個までの、すべての順番が対象になる
- `scripts/nvim-race-test.lua`: モデルの反例を、応答の時機を決めた模擬サーバーで本物の nvim に再生する

Java と、TLC v1.7.4 の `tla2tools.jar` が要る。
jar は `~/.cache/tla2tools/` に置くか、`TLA2TOOLS` で場所を渡す。
無ければ、`check.sh` が入手先を表示する。

## 守る性質

| 番号 | 性質 | 破れたときの害 |
| --- | --- | --- |
| R1 | 確定で置き換わるのは、候補を作ったときの単語だけ | 打った文字が候補に飲み込まれる |
| R2 | 確定は、後から打った文字を消さず、Enter と Tab を無かったことにしない | 打った文字か改行が消える |
| R3 | C と C++ では、名前を打ち終えた直後の Enter は、言語サーバーの準備と応答に依らず改行する | 別の名前に書き換わるか、頼んでいない `#include` が加わる |
| R4 | 自動で入る `;` は、問い合わせた呼び出しの直後にだけ付く | 無関係な式に `;` が付く |
| R5 | 応答の編集は、打った文字を消さない | 整形が、打ったばかりの文字を巻き戻す |

「名前を打ち終えた」は、打った単語が、先頭の候補の名前と同じか、どの候補の先頭とも一致しない状態を指す。
C と C++ のほかの言語では、確定すると import も加わる候補に限り、打ち終えた名前の Enter で確定してよい。
include も加えたいときは Tab で確定する。
`scripts/nvim-keys-test.lua` の K10 も、この区別を検査する。

## 対象のコード

| コード（`.config/nvim/lua/`） | モデルの手順 | 性質 |
| --- | --- | --- |
| `config/completion.lua` の `enter` と `tab`（`plugins/lsp.lua` の `<CR>` と `<Tab>` が呼ぶ） | `TakeKey` | R1、R2、R3 |
| `config/completion.lua` の `accept_tab` | `TakeKey`（候補の作り直し）、`AcceptStarts` | R1、R2 |
| `config/completion.lua` の `accept` と、blink.cmp の `completion/accept/init.lua` | `AcceptStarts`、`AcceptApplies` | R1、R2 |
| `config/pairs.lua` の `finish_call` と `finish_overloads` | `AcceptApplies`、`SignatureAnswers` | R4 |
| `config/typing.lua` の `on_key` と `ask` | `AsksFormat`、`FormatAnswers` | R5 |

モデルがコードと合っていることを最後に確かめたのは、このリポジトリが `3d5c74f`、blink.cmp が `78336bc`（v1.10.2）のとき。
`3d5c74f` からの変更は、次のコマンドで見る。

```bash
for f in plugins/lsp config/completion config/pairs config/typing; do
  git show 3d5c74f:.config/nvim/lua/$f.lua | diff - .config/nvim/lua/$f.lua
done
jq -r '."blink.cmp".commit' .config/nvim/lazy-lock.json
```

## 性質を守る仕組み

`check.sh` は、次の判定を 1 つずつ外したモデルも調べ、それぞれの性質が破れることを確かめる。

| 定数 | コードでの判定 | 外すと破れる性質と、その手順 |
| --- | --- | --- |
| `RebuildMenu` | 候補が今の行のものでなければ、Enter は改行し、Tab は候補を作り直す | R1、R3。`Wid` の候補が出ている間に `qqq` と Tab が続けて届くと、`qqq` ごと `Widget` に置き換わる。`get` と Enter が続けて届くと、改行せずに確定する |
| `AcceptAtOnce` | 確定が終わるまで `vim.wait` で待つ | R1、R2。Tab を押し、`completionItem/resolve` の応答を待つ間に `x` を打つと、`x` が消える |
| `BreakOnFullName` | 打ち終えた名前の Enter は改行する | R3。言語サーバーの準備ができる前に `rclcpp::Node` と Enter を打つと、バッファにある `LampNode` に書き換わる |
| `SemicolonCheck` | `;` を加えるのは、問い合わせた呼び出しの直後に続きが無いときだけ | R4。多重定義の `publish()` を確定し、応答の前に消して `value(1)` と打つと、`value(1);` になる |
| `FormatCheck` | 問い合わせた後に変更があれば、整形の応答を捨てる | R5。Enter の直後に打った文字が消える |

## コードを変えるとき

1. 変える前に `mise run nvim:verify` を流し、成功することを確かめる
2. 上の表で、変える関数に当たるモデルの手順を読む。分け方が変わるなら（1 つの処理が 2 つに分かれる、応答を待つ、判定を加えるか外す）、モデルを先に直す
3. コードを変え、もう一度流す
4. 結果を次のように読む

| 出力 | 意味 | すること |
| --- | --- | --- |
| `FAIL R…: expected …, got …` | 本物の nvim で性質が破れた | コードの不具合として直す。性質や期待値を緩めない。すぐに直さないなら、例の名前を `KNOWN` に加えて残す |
| `FAIL A…` | モデルの前提が、今の nvim か blink.cmp で成り立たない | モデルを直すまで、`check.sh` の結果を信用しない |
| `UNEXPECTED breaks` | 今の設定のモデルで性質が破れた | 反例の手順を `nvim-race-test.lua` に加えて再生する。再現すれば不具合、しなければモデルの誤り |
| `UNEXPECTED holds` | 判定を外しても破れない | モデルが粗くなり、破れを見つけられなくなっている。モデルを直す |

反例は、pstack の `/statechart` で読む。
`InsertKeys.cfg` をコピーし、`MaxKeys` を 4 に、外した判定の定数を `FALSE` に変えて渡すと、性質ごとの最短の手順が短い文で出る。

意図して挙動を変えたときは、性質の表、モデル、`nvim-race-test.lua` の期待値を同じ変更に含める。
確かめ終えたら、上のコミットを新しいものへ進める。

## 前提と範囲

- カーソルは、打っている行の末尾にある。途中への挿入と、待つ間のカーソルの移動は調べていない
- 言語サーバーの準備ができていれば、打ち終えた名前と同じ候補が先頭に来るものとしている
- 確定した Enter では整形を求めない。この判定（`config/typing.lua` の `accepted`）はモデルに含めていない。`scripts/nvim-typing-test.lua` の T4 が検査する
- 名前の長さは 2 文字、キーは「文字」「`)`」「Backspace」「Enter」「Tab」の 5 種類
- 確定の応答を待つ間に出直した候補の確定は、モデルに含めていない
- 候補が画面に出てから、読む間もなく Enter を押した場合の結果は決めていない
- `config/imports.lua`、`config/jev.lua`、スニペットの欄の移動、マクロの記録と再生は対象外
- 応答がいつか届くこと（活性）は調べていない。届かなければ、整形と `;` が入らないだけになる
