# pstack モードの日本語の文章

poteto-mode は、文章を unslop に、文書と PR の本文とコミットメッセージを technical-writing に回す。
日本語の文章では、次のとおりに置き換える。

- 人が読む日本語の文書（README などの docs、PR と Issue の本文、レポート）は、コミットや投稿の前に yomiyasu で推敲する。コミットの前に deslop を通すのと同じ位置づけにする
- 日本語の文章には unslop を使わない。英語向けの規則で、yomiyasu と役割が重なるため
- 日本語の文書に technical-writing を使うときは、構成（Diátaxis）だけに使い、文の推敲は yomiyasu に任せる
- チャットの返答とコミットメッセージには yomiyasu を使わない

# UI を作るとき

UI、ダッシュボード、HTML のモックアップを作る前に、my:ui-brief スキルで利用者、使う場所、利用者がその場で判断することを決め、プロジェクトに brief.md と ui.toml を置く。
作った後、人に見せる前に、my:ui-check スキルで全部の状態を描画して検査する。
poteto-mode の Prototype では、手順2で参考を集める前に my:ui-brief を使い、手順5で control-ui を使って確かめた後に my:ui-check を実行する。

UI のラベル、ボタンの文字、用語集には yomiyasu も unslop も使わない。
プロジェクトの ui.toml の用語集に従う。
