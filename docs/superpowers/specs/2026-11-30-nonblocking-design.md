# 発話・AIの返事・robotへの命令を待たない作り

## 目的

iPhoneのReactで、robotが考えている間や話している間も、頭が顔の向きを追い続けるようにする。そのために、controllerの`Session`の命令と、robotの音声再生が、終わるまでほかの処理を止めないようにする。待つ必要がある呼び出しは、今の書き方のまま待つ。

## 待っている所

### controller（iPhoneのVMは直列queue1本）

| 呼び出し | 待つもの | 長さ |
|---|---|---|
| `s.chat` / `Mind#respond` | `FoundationModel::Session#respond`・`#choose`のC関数がVMのthreadを止める | 最大10s |
| `Mind#correct`（Reactで文字を読んだとき） | 同上 | 最大4s |
| `s.speak_audio` / `s.say` | upload（2048Bごとにrobotの応答を待つ）、再生時間（`n/8`+1000ms）、`audio_done`のpoll | 発話の長さ+1s以上 |
| `s.face` / `s.led` / `s.text` / `s.servo` / `s.torque` | robotの応答（BLE往復） | 1回ごとに往復1つ、上限3s |
| `s.selftest` / `s.read_pos` | robotの応答と、その中身 | 同上 |
| Swiftの`ContentView.loop` | `<mode>_step`のあと`speakLines`（TTS合成と`speak_audio`）を待ってから1.5s休む | 上の合計 |

### robot（`LinkLoop#tick`は20ms周期）

| 処理 | 止めるもの |
|---|---|
| `Remote#perform_audio_play` → `AW88298#play_ulaw` | 発話を全部I2Sに書き終えるまで、BLE event・dRuby request・touch・LEDの処理が止まる |
| `text`（字幕の描画、`glyph16`） | 描き終えるまでtickが進まない |
| `face`（顔の描画） | 同上 |

## DSLの書き方

blockもkeywordも付けない呼び出しは、今と同じく終わるまで待って結果を返す。`wait: false`を付けると、頼んだだけで戻り、`Pending`を返す。結果が要るときは、あとの`step`や`tick`で`Pending`に問う。

```ruby
reply = s.chat("こんにちは")                # 返事が来るまで待つ
job   = s.chat("こんにちは", wait: false)   # 頼んですぐ戻る
job.done?                                  # 返事が来ていればtrue（待たない）
job.value                                  # 返事（来ていなければ待つ）

s.say("やあ")                              # 鳴り終わるまで待つ
s.say("やあ", wait: false)                 # 合成とuploadをして再生を頼み、すぐ戻る

detail = s.servo(yaw_left: 30)             # robotの応答（受けた時点の姿勢）を待つ
s.servo(yaw_left: 30, wait: false)         # 送るだけ。応答は後で読む
```

`Pending`は`done?`と`value`だけを持つ。`done?`は待たずに状態を見る。`value`は終わるまで待つ。失敗は`value`で例外になる。

robotのDSL（`StackChan.robot do |bot| … end`）の書き方は変えない。`bot.on_touch`・`bot.every`・`bot.remote`のhandlerは20msのtickの中で短く走る。発話の再生や`flash:`付きのLEDのように時間のかかるものは、engineがtickごとに少しずつ進める。

### 選んだ形と、ほかの案

| 案 | 書き方 | 依存 | 実装量 | test | 実行時overhead |
|---|---|---|---|---|---|
| **A: `wait: false`で`Pending`を返す（推奨）** | `s.chat(t, wait: false).done?` | 無し | 中（`Pending`1つ、各命令に`wait:`） | 時計を進めて`done?`を見るだけ | poll1回ごとに状態確認だけ |
| B: blockを渡すと待たない | `s.chat(t) { \|s, reply\| … }` | 完了をtickで配る仕組み | 中〜大（Daemonに完了queue） | blockの呼ばれる順を固定する仕組みが要る | iOSのtickは1s周期なので、完了の配達が最大1s遅れる |
| C: 待たない動詞を別に持つ | `s.ask(t)` / `s.answer` | 無し | 動詞が倍になる | 易しい | Aと同じ |

推奨はA。理由: `AutoDemo`は`step`ごとに状態を見る作りで、`Pending`をstepで問う形がそのまま合う。動詞を増やさず、待つ・待たないを同じ名前で書ける。

## 形

### picoruby-foundation-model

- `Session#ask(prompt, fields = nil, timeout_ms:)`は生成を始めてすぐ戻る。`fields`は`choose`と同じHash。
- `Session#answer`は、生成中は`nil`、済めば`respond`か`choose`と同じ値を返す。timeoutと失敗は`answer`で`TimeoutError`・`GenerationError`になる。1つのSessionで同時に頼めるのは1件で、生成中の`ask`は前の生成を取り消す。
- 今の`respond`・`choose`はそのまま残す（Macのsidecarと、待つ呼び出しが使う）。

### controller

- `Pending`（`done?` / `value`）を足す。`Session`の命令は`wait: false`で`Pending`を返す。
- `s.chat(text, wait: false)`: `Mind#ask`で頼む。`done?`のたびに`Mind#answer`を問い、返事が来たら`on_reply`のhandlerを走らせ、`last_heard`を記録する。
- `s.say` / `s.speak_audio`の`wait: false`: uploadと`audio_play`まで行って戻る。`done?`はrobotの`audio_done`を問う。built-in actionに`play_audio`（`speak_audio`の`wait: false`）を足し、Swiftはこれを呼ぶ。
- `s.face` / `s.led` / `s.text` / `s.servo` / `s.torque`の`wait: false`: dRubyのrequestを書いて戻る。BLEの1本の流れでは応答が送った順に返るので、`Central`は応答待ちのFIFOを持ち、`done?`・`value`・次の待つ呼び出しが、来た順に応答を読む。
- `AutoDemo`:
  - 問いかけは`s.chat(prompt, wait: false)`で頼み、各stepで`done?`を見る。考えている間も、表情の真似と顔の向きへの追従を続ける。考えている間の各stepは`auto thinking`の行を足す。
  - 返事が来たstepで、AIの選んだ表情を出し、`speak=<返事>`を出す。次の問いかけは、返事が来てから`ai_every` step後にする。
  - Reactの文字読みは、`Mind#correct`も`ask`/`answer`で頼み、直った文が来たstepで字幕を出して問いかけを頼む。
- Swiftの`ContentView.loop`は`speakLines`を待たない。発話は別のTaskで順に合成し、`play_audio`へ渡す。

### robot

- `AW88298`に、少しずつ書く再生を足す。`start(ulaw)`で始め、`feed(now_ms)`をtickごとに呼ぶ。I2SのDMAに積んだ量（書いたms−経ったms）が一定を下回る間だけ、短い塊を復号して書くので、`I2S#write`がDMAの空きを待って止まらない。最後に無音を同じやり方で書く。
- `Remote#perform_audio_play`はtickごとに`feed`を呼び、再生中は真を返す（linkの`release_after`を延ばす）。
- 再生中に`audio_begin`から`audio_play`まで届いたら、今の再生の後に流す。待てるのは1件で、さらに届いたら待っている方を置き換える。`audio_done`は、最後に頼まれた音声が鳴り終わると真になる。
- 字幕と顔の描画は、描く範囲を1tickごとに分けて進める。

## 確かめ方

- pc suite: 時計を進めて、`Pending`の`done?`が返事の前は偽、後は真になること。`AutoDemo`が考えている間も`servo`を送り続け、返事のstepで`speak=`を出すこと。
- device suite: `AW88298#feed`が1回に書く量がDMAの残りを超えないこと。再生中のtickでもdRuby requestに応えること。再生中に届いた次の音声が、前の再生の後に流れること。
- 実機: iPhoneのReactで、考えている間と話している間も`auto servo=`の行が出て、`robot=`の答えが前の命令の位置に届いていること。
