# 発話・AIの返事・robotへの命令を待たない作り

## 目的

iPhoneのReactで、robotが考えている間や話している間も、頭が顔の向きを追い続けるようにする。待たせたくない処理は`Task.new { }`で包み、待つ処理は今の書き方のまま待つ。

## DSLの書き方

mruby-taskの`Task`を使う。新しい語は足さない。

```ruby
reply = s.chat("こんにちは")               # 返事が来るまで待つ
talk  = Task.new { s.chat("こんにちは") }   # 頼んですぐ戻る
talk.status == :DORMANT                    # 済んでいればtrue（待たない）
talk.value                                 # 済んだ後の返事。例外で終わったらその例外
talk.join                                  # 済むまで待つ
```

- `Task#value`は待たずに今の結果を返す（済む前は`nil`）。`status`が`:DORMANT`になってから読む。
- `Task.new`のblockは`self`がトップレベルの`main`で走る。block内で使うreceiverは先にlocal変数へ取る（`mind = @mind; Task.new { mind.correct(text) }`）。
- robotのDSL（`StackChan.robot do |bot| … end`）のhandlerでも同じ書き方になる。robotの`LinkLoop`は`Task::Queue#pop`で20ms待つので、その間にほかのTaskが回る。

## 待っている所と、待たなくする方法

### controller

| 呼び出し | 今の待ち方 | 待たなくする方法 |
|---|---|---|
| `s.chat`（`Mind#respond`） | `FoundationModel::Session#respond`・`#choose`のC関数が最大10s threadを止める | gemの`respond`・`choose`を、Swiftで生成を始めるC関数と結果を問うC関数に分け、Ruby側で`sleep_ms`しながら問う。Ruby APIは変えない。呼ぶ側は`Task.new { }`で包む |
| `Mind#correct`（Reactの文字読み） | 同上（最大4s） | 同上 |
| `s.speak_audio` / `s.say` | upload、再生時間の`sleep_ms`、`audio_done`のpollの間、linkを持ったまま | chunkを1つ送るたびと再生を待つ間は`unlocked`でlinkを手放し、ほかのtaskの命令がchunkの間に入る。別の音声は送り終わるまで待つ |
| `s.face` / `s.led` / `s.text` / `s.servo` / `s.torque` / `s.selftest` / `s.read_pos` | robotの応答（BLE往復1回、上限3s） | 呼ぶ側が`Task.new { }`で包めば待たない。linkは1本なので、Task同士は`Daemon`の`@token`で順番に使う |
| Swiftの`ContentView.loop` | `<mode>_step`の後、TTS合成と`speak_audio`を待ってから1.5s休む | `speakLines`を待たない。発話は別のSwift Taskで順に合成して`speak_audio`へ渡す。`speak_audio`は`App.later`のtaskで走るのでVMを止めず、callbackは鳴り終わってから返るので次の発話はその後になる |
| Swiftのボタン・Connect・modeのstep（`VMExecutor.call`） | `vm_call`がactionの終わりまでVMの直列queueを止め、Chatが考えている間はほかのボタンも`tick`も待つ | `App.later`がactionを`Task`で始めてすぐ戻り、Swiftは`vm_pump`のあと`App.results`で済んだ順に受け取る |
| iOSのSpeakボタン・Chatボタン | 押すたびに発話が積まれる | 押したボタンは、そのactionとその発話が済むまで押せない。Speakは、待っているactionか発話がある間は押せない |

### robot

| 処理 | 今の待ち方 | 待たなくする方法 |
|---|---|---|
| `Remote#perform_audio_play` → `AW88298#play_ulaw` | 発話を全部I2Sに書き終えるまで`LinkLoop#tick`が止まり、BLE eventもdRuby requestも処理されない | 再生を`Task`で走らせる。I2SのDMAに積んだ量（書いたms−経ったms）が一定を下回るときだけ短い塊を書き、上回る間は`sleep_ms`で譲る。`I2S#write`はDMAの空きを待たずに戻る |
| 再生中に次の音声が届く | `audio_begin`が再生中のbufferを捨てる | 今の再生の後に流す。待てるのは1件で、さらに届いたら待っている方を置き換える。`audio_done`は、最後に頼まれた音声が鳴り終わると真になる |
| `text`（字幕、`glyph16`）・`face`の描画 | 描き終えるまで`tick`が止まる | 描画は1つの描画Taskだけが行い、Dispatcherは描く内容を渡してすぐ応答する。描画中に次が来たら、描き終えた後に最新の1件だけを描く（SPIを2つのTaskから触らない） |

## 下回りの直し

### R2P2-darwinのbridge（iOS・watchOS）

`vm_call`は呼び出しごとに`mrb_task_run`を回し、これはready・waiting・suspendedのTaskが1つも無くなるまで戻らない（`mruby-task/src/task.c`の`task_run_body`）。そのため、呼び出しの中で`Task.new`すると、そのTaskが済むまで呼び出しが戻らない。

- `vm_call`は`mrb_task_run_once`を回し、自分の呼び出しのTaskが済んだ時点で戻る。ほかのTaskは生かしておく。
- 生きているTaskがある間、bridgeはVMの直列queueの上で短い間隔ごとに`mrb_task_run_once`を回し、呼び出しの無い間もTaskを進める。
- StackChanに依らない一般の修正として、R2P2-darwinに入れる。

### picoruby-foundation-model

- Swiftに`fmm_session_start(handle, prompt, spec, timeout_ms)`と`fmm_session_poll(handle, text_out)`（済み・失敗・timeout・生成中の4つを返す）を足す。1つのSessionで同時に生成できるのは1件で、生成中の`start`は前の生成を取り消す。
- Rubyの`respond`・`choose`は、`start`の後に`sleep_ms`しながら`poll`する。引数、戻り値、例外は今のまま。

### controller

- `Session`の命令は、呼んだTaskがlinkを持っていなければ`Daemon`から借りる。actionの中から呼んだときは今と同じで、借り直さない。`Task.new { s.chat(...) }`はそのまま動く。
- `s.chat`は考えている間`unlocked`でlinkを手放す（今のまま）。`speak_audio`はchunkの合間と再生を待つ間も手放す。

### AutoDemo

- 問いかけは`Task.new { s.chat(asked, speak: false) }`で頼み、各stepで`status`を見る。考えている間も、表情の真似と顔の向きへの追従を続け、`auto thinking`の行を足す。
- 済んだstepで、AIの選んだ表情を出し、`speak=<返事>`を出す。次の問いかけは、返事が来てから`ai_every` step後にする。
- Reactの文字読みは、`Mind#correct`も`Task`で頼み、直った文が来たstepで字幕を出して問いかけを頼む。

## 消すもの

- `AW88298#play_ulaw`の、発話を1回で全部書く経路と、その後に無音を1回で書く`Remote::SILENCE_TAIL`の書き込み（無音も同じ塊の書き方で書く）。
- Swiftの`loop`の中の`await speakLines(result)`。

## 確かめ方

- pc suite（host VMは本物の`Task`を持つ）: `AutoDemo`が考えている間も`servo`を送り、返事が来たstepで`speak=`を出すこと。`Task`の中の`s.chat`が、actionの持つlinkと順番に使われること。
- device suite: 再生のTaskが1回に書く量がDMAの残りを超えないこと。再生中もdRuby requestに応えること。再生中に届いた次の音声が前の再生の後に流れること。
- picoruby-foundation-model: Macのexampleで、`respond`と`choose`が今と同じ値を返し、生成中に別のTaskが進むこと。
- R2P2-darwin: 呼び出しの中で作ったTaskが、呼び出しが戻った後も進んで済むこと。
- 実機: iPhoneのReactで、考えている間と話している間も`auto servo=`の行が出て、`robot=`の答えが前の命令の位置に届いていること。
