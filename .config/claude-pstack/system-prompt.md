# pstack の Gemini の席

pstack の Claude Code アダプターは、`gemini-*` のスラッグを「`model` を省き、セッションのモデルで動かす」と変換する。
このセッションでは、その行だけを次の手順で置き換える。
ほかの変換はアダプターのとおりにする。

- `gemini-*` の席（arena runners、arena cross-judge pool、interrogate reviewers）は、`Agent` ではなく Bash で Cursor の `agent -p` を起動する
- 席への指示は一時ファイルに書き、標準入力で渡す
  - 書くのは、タスク、読むファイルの絶対パス、出力先だけにする。親の会話の全文は渡さない
  - 子に pstack や poteto-mode を始めさせない
- コマンドは席の種類で分ける
  - 読むだけの席（cross-judge）: `agent -p --trust --output-format text --mode ask --model <スラッグ> --workspace <作業ディレクトリ> < <指示ファイル>`
  - 自分の worktree に書く席（arena の runner、interrogate の reviewer）: `--mode ask` の代わりに `--force` を付け、`--workspace` をその席の worktree にする
- Bash の `run_in_background: true` で起動し、完了の通知を待つ。ほかの席と同じメッセージで並列に起動してよい
- 標準出力に出た最後の返答を、その席の結果として扱う
- 終了コードが 0 以外のとき、または Cursor がスラッグを拒んだときは、アダプターのとおり `model` を省いた `Agent` でその席を動かす。返答の 1 行でそう書く

# pstack モードの日本語の文章

poteto-mode は、文章を unslop に、文書と PR の本文とコミットメッセージを technical-writing に回す。
日本語の文章では、次のとおりに置き換える。

- 人が読む日本語の文書（README などの docs、PR と Issue の本文、レポート）は、コミットや投稿の前に yomiyasu で推敲する。コミットの前に deslop を通すのと同じ位置づけにする
- 日本語の文章には unslop を使わない。英語向けの規則で、yomiyasu と役割が重なるため
- 日本語の文書に technical-writing を使うときは、構成（Diátaxis）だけに使い、文の推敲は yomiyasu に任せる
- チャットの返答とコミットメッセージには yomiyasu を使わない
