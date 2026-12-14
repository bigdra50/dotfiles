----------------------------- MODULE InsertKeys -----------------------------
(***************************************************************************)
(* 挿入モードで打ったキーと、後から届く応答の順番のモデル。                  *)
(*                                                                         *)
(* 対応するコード（.config/nvim/lua/）                                      *)
(*   TakeKey          plugins/lsp.lua の blink.cmp の <CR> と <Tab>、       *)
(*                    config/completion.lua の enter、tab、typed_out       *)
(*   AcceptStarts     config/completion.lua の accept                       *)
(*   AcceptApplies    blink.cmp の completion/accept/init.lua。             *)
(*                    completionItem/resolve の応答か、100 ms の時間切れ    *)
(*   AsksFormat       config/typing.lua の on_key が予約する処理            *)
(*   FormatAnswers    config/typing.lua の ask のコールバック               *)
(*   SignatureAnswers config/pairs.lua の finish_overloads のコールバック   *)
(*   ServerGetsReady  言語サーバーが、打っている名前を答えられるようになる  *)
(*                                                                         *)
(* 前提（scripts/nvim-race-test.lua の A1〜A3 が本物の nvim で確かめる）    *)
(*   - 予約した処理と応答のコールバックは、未処理のキーがある間は走らない   *)
(*   - 候補の一覧は、未処理のキーが無くなった時点の行から作り直される       *)
(*   - 割り当てが返した <Cmd> は、未処理のキーより先に走り、その中で        *)
(*     vim.wait を待つ間も、未処理のキーは処理されない                      *)
(*                                                                         *)
(* カーソルはいつも末尾にある。名前は FullLen 文字で打ち終わる。            *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS
  MaxKeys,          \* 打つキーの数の上限
  FullLen,          \* 名前の長さ
  RebuildMenu,      \* TRUE: 候補が今の行のものでなければ、Enter は改行し、Tab は候補を作り直してから確定する
  AcceptAtOnce,     \* TRUE: 確定が終わるまで、次のキーを処理しない
  BreakOnFullName,  \* TRUE: 名前を打ち終えていれば、Enter は候補に依らず改行する
  SemicolonCheck,   \* ; を加える条件。"call": 問い合わせた呼び出しの直後に続きが無い、"paren": カーソルの直前が )
  FormatCheck       \* TRUE: 整形は、問い合わせた後に変更が無いときだけ反映する

Kinds == {"letter", "close", "back", "enter", "tab"}

VARIABLES
  pressed,   \* 打ったキーの数。キーの番号は打った順に 1, 2, ...
  queue,     \* 打ったが、nvim がまだ処理していないキー
  text,      \* バッファ。要素は Item
  tick,      \* changedtick
  menu,      \* 出ている候補。saw は、候補を作ったときの単語
  accept,    \* 途中の確定
  wantsFormat, asked, \* 予約した整形と、応答を待つ問い合わせ
  ready,     \* 言語サーバーが、打っている名前を答えられるか
  lost,      \* 効き目が無かったキーと、後の処理が消した文字の番号。by は消した処理
  fullEnter  \* 名前を打ち終えた直後の Enter と、その動き

vars == <<pressed, queue, text, tick, menu, accept, wantsFormat, asked, ready, lost, fullEnter>>

Item(s, id) == [s |-> s, id |-> id, saw |-> <<>>, took |-> <<>>, call |-> 0]
Ids(t) == [i \in 1..Len(t) |-> t[i].id]
Elems(s) == {s[i] : i \in 1..Len(s)}

\* 末尾の単語が始まる手前の位置
Start(t) ==
  LET others == {i \in 1..Len(t) : t[i].s # "letter"}
  IN IF others = {} THEN 0 ELSE CHOOSE i \in others : \A j \in others : j <= i
Word(t) == Ids(SubSeq(t, Start(t) + 1, Len(t)))

NoMenu == [saw |-> <<>>, shows |-> "none"]
NoAccept == [phase |-> "none", key |-> 0, saw |-> <<>>, start |-> 0]

\* longer は続きを補う候補、itself は打った名前そのもの、import は確定すると include も加わる同じ名前、
\* other は途中が一致しただけの、バッファの中の別の単語
Menu(t, r) ==
  LET w == Word(t)
      joined == Start(t) > 0 /\ t[Start(t)].s = "word"
  IN [saw |-> w,
      shows |-> IF w = <<>> \/ joined \/ Len(w) > FullLen THEN "none"
                ELSE IF Len(w) < FullLen THEN "longer"
                ELSE IF r = "no" THEN "other" ELSE r]

Init ==
  /\ pressed = 0 /\ queue = <<>> /\ text = <<>> /\ tick = 0
  /\ menu = NoMenu /\ accept = NoAccept
  /\ wantsFormat = FALSE /\ asked = {}
  /\ ready = "no" /\ lost = {} /\ fullEnter = {}

(* ---- 打つ人 ---- *)

YouPress ==
  /\ pressed < MaxKeys
  /\ \E k \in Kinds : queue' = Append(queue, [id |-> pressed + 1, kind |-> k])
  /\ pressed' = pressed + 1
  /\ UNCHANGED <<text, tick, menu, accept, wantsFormat, asked, ready, lost, fullEnter>>

(* ---- nvim がキーを 1 つ処理する ---- *)

\* 行が変わる。候補を作り直すのは、未処理のキーが無くなったときだけ
Put(t, rest) ==
  /\ text' = t /\ tick' = tick + 1
  /\ menu' = IF rest # <<>> THEN menu ELSE IF accept.phase = "resolving" THEN NoMenu ELSE Menu(t, ready)

\* 予約した確定が走るのは、未処理のキーが無くなって候補が作り直された後になる。すぐに確定するなら、作り直しは間に合わない
BeginAccept(k, rest) ==
  /\ UNCHANGED <<text, tick, wantsFormat>>
  /\ IF accept.phase # "none"
     THEN lost' = lost \cup {[id |-> k.id, by |-> "accept"]} /\ UNCHANGED <<menu, accept>>
     ELSE /\ accept' = [NoAccept EXCEPT !.phase = "scheduled", !.key = k.id]
          /\ menu' = IF RebuildMenu \/ (rest = <<>> /\ ~AcceptAtOnce) THEN Menu(text, ready) ELSE menu
          /\ UNCHANGED lost

TakeKey ==
  /\ queue # <<>>
  /\ AcceptAtOnce => accept.phase = "none"
  /\ LET k == Head(queue)
         rest == Tail(queue)
         old == menu.shows # "none" /\ menu.saw # Word(text)
         full == Len(Word(text)) = FullLen
     IN
     \* 作り直しが時間内に終わらなければ、候補の無い Tab として扱う
     \E m \in IF ~RebuildMenu \/ ~old THEN {menu}
              ELSE IF k.kind = "tab" THEN {Menu(text, ready), NoMenu} ELSE {NoMenu} :
     /\ queue' = rest
     /\ CASE k.kind \in {"letter", "close"} ->
               Put(Append(text, Item(k.kind, k.id)), rest) /\ UNCHANGED <<accept, wantsFormat, lost, fullEnter>>
          [] k.kind = "back" ->
               /\ Put(IF text = <<>> THEN text ELSE SubSeq(text, 1, Len(text) - 1), rest)
               /\ UNCHANGED <<accept, wantsFormat, lost, fullEnter>>
          [] k.kind = "enter" ->
               LET accepts == m.shows \in {"longer", "import", "other"} /\ ~(BreakOnFullName /\ full) IN
               /\ fullEnter' = IF full THEN fullEnter \cup {IF accepts THEN "accept" ELSE "newline"} ELSE fullEnter
               /\ IF accepts THEN BeginAccept(k, rest)
                  ELSE Put(Append(text, Item("newline", k.id)), rest) /\ wantsFormat' = TRUE /\ UNCHANGED <<accept, lost>>
          [] k.kind = "tab" ->
               /\ UNCHANGED fullEnter
               /\ IF m.shows # "none" THEN BeginAccept(k, rest)
                  ELSE Put(Append(text, Item("indent", k.id)), rest) /\ UNCHANGED <<accept, wantsFormat, lost>>
  /\ UNCHANGED <<pressed, asked, ready>>

(* ---- 予約した処理と、応答 ---- *)

\* 予約した処理とコールバックが走れるとき
Idle == queue = <<>> \/ (AcceptAtOnce /\ accept.phase # "none")

AcceptStarts ==
  /\ Idle /\ accept.phase = "scheduled"
  /\ IF menu.shows = "none"
     THEN accept' = NoAccept /\ lost' = lost \cup {[id |-> accept.key, by |-> "accept"]}
     ELSE accept' = [accept EXCEPT !.phase = "resolving", !.saw = menu.saw, !.start = Start(text)] /\ UNCHANGED lost
  /\ menu' = NoMenu
  /\ UNCHANGED <<pressed, queue, text, tick, wantsFormat, asked, ready, fullEnter>>

\* 候補は、単語の始まりから今のカーソルまでを置き換える
AcceptApplies ==
  /\ Idle /\ accept.phase = "resolving"
  /\ LET start == IF accept.start <= Len(text) THEN accept.start ELSE Len(text)
         took == Ids(SubSeq(text, start + 1, Len(text)))
     IN \E s \in {"word", "call"} :
          /\ text' = Append(SubSeq(text, 1, start),
                            [Item(s, accept.key) EXCEPT !.saw = accept.saw, !.took = took])
          /\ lost' = lost \cup {[id |-> i, by |-> "accept"] : i \in {j \in Elems(took) : j > accept.key}}
          /\ asked' = IF s = "call" THEN asked \cup {[what |-> "signature", tick |-> tick + 1, call |-> accept.key, text |-> <<>>]}
                      ELSE asked
  /\ tick' = tick + 1 /\ accept' = NoAccept
  /\ UNCHANGED <<pressed, queue, menu, wantsFormat, ready, fullEnter>>

AsksFormat ==
  /\ Idle /\ wantsFormat
  /\ wantsFormat' = FALSE
  /\ asked' = asked \cup {[what |-> "format", tick |-> tick, call |-> 0, text |-> text]}
  /\ UNCHANGED <<pressed, queue, text, tick, menu, accept, ready, lost, fullEnter>>

\* 空白だけを直すので、問い合わせた時点の文字はそのまま残る
FormatAnswers ==
  /\ Idle
  /\ \E a \in asked :
       /\ a.what = "format"
       /\ asked' = asked \ {a}
       /\ IF FormatCheck /\ a.tick # tick THEN UNCHANGED <<text, tick, lost>>
          ELSE /\ text' = a.text /\ tick' = tick + 1
               /\ lost' = lost \cup {[id |-> i, by |-> "answer"] : i \in Elems(Ids(text)) \ Elems(Ids(a.text))}
  /\ UNCHANGED <<pressed, queue, menu, accept, wantsFormat, ready, fullEnter>>

SignatureAnswers ==
  /\ Idle
  /\ \E a \in asked :
       /\ a.what = "signature"
       /\ asked' = asked \ {a}
       /\ LET ok == /\ text # <<>>
                    /\ IF SemicolonCheck = "call" THEN text[Len(text)].s = "call" /\ text[Len(text)].id = a.call
                       ELSE text[Len(text)].s \in {"call", "close"}
          IN IF ok THEN text' = Append(text, [Item("semicolon", 0) EXCEPT !.call = a.call]) /\ tick' = tick + 1
             ELSE UNCHANGED <<text, tick>>
  /\ UNCHANGED <<pressed, queue, menu, accept, wantsFormat, ready, lost, fullEnter>>

ServerGetsReady ==
  /\ Idle /\ ready = "no"
  /\ ready' \in {"itself", "import"}
  /\ menu' = IF menu.shows = "other" THEN [menu EXCEPT !.shows = ready'] ELSE menu
  /\ UNCHANGED <<pressed, queue, text, tick, accept, wantsFormat, asked, lost, fullEnter>>

Finished ==
  /\ pressed = MaxKeys /\ queue = <<>> /\ accept.phase = "none" /\ ~wantsFormat /\ asked = {}
  /\ UNCHANGED vars

Next ==
  \/ YouPress \/ TakeKey \/ AcceptStarts \/ AcceptApplies \/ AsksFormat
  \/ FormatAnswers \/ SignatureAnswers \/ ServerGetsReady \/ Finished

Spec == Init /\ [][Next]_vars

(* ---- 守る性質 ---- *)

\* R1 確定で置き換わるのは、候補を作ったときの単語だけ
AcceptReplacesOnlyItsWord ==
  \A i \in 1..Len(text) : text[i].s \in {"word", "call"} => text[i].saw = text[i].took

\* R2 確定は、後から打った文字を消さず、Enter と Tab を無かったことにしない
AcceptLosesNoKey == \A l \in lost : l.by # "accept"

\* R3 C と C++ では、名前を打ち終えた直後の Enter は、言語サーバーの準備と応答に依らず改行する
EnterAfterFullNameBreaksLine == "accept" \notin fullEnter

\* R4 自動で入る ; は、問い合わせた呼び出しの直後にだけ付く
SemicolonFollowsItsCall ==
  \A i \in 1..Len(text) :
    text[i].s = "semicolon" => i > 1 /\ text[i - 1].s = "call" /\ text[i - 1].id = text[i].call

\* R5 応答の編集は、打った文字を消さない
AnswerLosesNoKey == \A l \in lost : l.by # "answer"
=============================================================================
