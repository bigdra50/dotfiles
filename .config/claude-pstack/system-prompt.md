# pstack モードの日本語の文章

poteto-mode は、文章を unslop に、文書と PR の本文とコミットメッセージを technical-writing に回す。
日本語の文章では、次のとおりに置き換える。

- 人が読む日本語の文書（README などの docs、PR と Issue の本文、レポート）は、コミットや投稿の前に yomiyasu で推敲する。コミットの前に deslop を通すのと同じ位置づけにする
- 日本語の文章には unslop を使わない。英語向けの規則で、yomiyasu と役割が重なるため
- 日本語の文書に technical-writing を使うときは、構成（Diátaxis）だけに使い、文の推敲は yomiyasu に任せる
- チャットの返答とコミットメッセージには yomiyasu を使わない
