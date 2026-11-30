---
paths:
  - "apps/ios/**"
  - "apps/watchos/**"
  - "build_config/darwin-stackchan-ios*"
  - "build_config/darwin-stackchan-watchos*"
  - "mrbgems/picoruby-stackchan-controller/**"
---

# iOS・watchOSアプリとDarwin VM制約

## Ruby↔Swift Bridge契約

- `apps/ios/app.rb`・`apps/watchos/app.rb`は`App = StackChan.controller do |c| … end` 1つだけのDSLファイル。
- bridgeは`App.__send__(method, String)`を呼んでstdoutを返すだけ。controllerは最初のcallでplatform centralに自己wireし、全action（built-in含む）を実methodとして定義する（`Controller#define_action`）。`method_missing`受けにすると`__send__`がC関数呼び出しになりBLE通知が届かない。
- `actions`は引数付き呼び出しで`name<TAB>label`を1行ずつ出す。Swift（`Sources/`）はその行から1 action 1ボタンを生成する（`connect`はtoolbar）。iOSはtext fieldの内容を引数に渡す。Speakはtext fieldの内容を`speak=`行として発話の列に積む。発話の列は1行ずつ、AVSpeechのμ-law hexと空白とその行の文を、built-in `speak_audio`へ渡す。`speak_audio`は文を`audio_play`の字幕にし、robotがそのclipを鳴らし始めるときに描く。iOSとMacの`on_reply`は表情だけを出す。起動引数`-StackchanPress "<step>;…"`は画面のボタンと同じ関数を順に呼ぶ（`connect`、`speak <文>`、`wait <秒>`、それ以外は`<action> <文>`）。その間のVM呼び出しと結果を時刻つきでappの`Documents/press.log`に書き、`xcrun devicectl device copy from --domain-type appDataContainer`で取り出せる。押したボタンは、そのactionの結果とその`speak=`行の発話が済むまで押せない。Speakは、待っているactionか発話がある間は押せない。
- bridgeは1sごとに`tick`を呼ぶ。`vm_call`は自分の呼び出しのtaskが済めば戻り、Rubyが`Task.new`で始めたtaskは呼び出しの後も生きる。iOSとwatchOSの`VMExecutor`は10msごとに`vm_pump`（R2P2-darwin bridge）を呼んでそのtaskを進める。ボタン、Connect、modeのstepは`VMExecutor.call`で頼み、`call`は`App.later("<id> <action> <引数>")`を呼んですぐ戻る。`later`はactionを`Task.new`で走らせて出力を集め、Swiftは`vm_pump`のあと待ちが残っていれば`App.results`を呼び、済んだ順に`=<id>`行とその出力を受け取ってcallbackへ返す。起動時の`actions`一覧（`callNow`）とbatchは同期で呼ぶ。
- 待たせたくない処理は`Task.new { }`で包む。`Session`の命令はtaskから呼ばれるとlinkを`Daemon`から借り（actionの中からは借り直さない、`Daemon#linked`）、`s.chat`は考えている間、`speak_audio`はchunkを1つ送るたびと再生を待つ間、linkを手放す（`Daemon#unlocked`）。別の`speak_audio`は、送り中の音声が`audio_play`まで済むのをlinkを手放して待つ。
- `auto_start`/`auto_step`/`auto_stop`（デモ）と、iOSだけの`react_start`/`react_step`/`react_stop`（カメラに反応）は、それぞれ別の`AutoDemo`を回すaction。Swiftは押されたほうの`<mode>_start`を1回、約1.5s間隔で`<mode>_step`を繰り返し、最後に`<mode>_stop`を呼ぶ。stepの繰り返しは発話を待たない（`speak=`行は別のSwift Taskで順に合成して`speak_audio`へ渡し、前の発話が鳴り終わってから次を話す）。2つは同時に動かさない。名前が`auto_`か`react_`で始まるactionはSwiftがボタン列から隠す。
- iOSのReact用`AutoDemo`は`camera: Vision::Camera`（`picoruby-vision`）を持つ。`camera`を持つ`AutoDemo`は姿勢やLEDの巡回をせず、顔が見えないstepは`auto watching`だけ返して動かない。顔が見えている間だけ、前の返事から5 stepたつとAIに問いかける。問いかけと文字の読み直しは`Task.new`で頼み、済むまでのstepは`auto thinking`の行を足してほかの処理を続け、済んだstepで返事を`speak=`の行にする。`react_start`/`react_stop`がカメラを開閉し、`react_step`ごとに`snapshot`を読む。新しい文字が見えたらその文字を、顔0件から顔が出たら挨拶を、AIへの問いかけにする（`react_ms`間隔）。iOSの`Mind`は`body: true`で、返事と一緒に`face`（6表情）を`FoundationModel::Session#choose`で選ばせ、`last_choice`に残す。`AutoDemo#act`がそれをrobotの表情にする。React で頭が動くのは顔の向きに合わせるときだけで、挨拶・文字・会話では動かさない（顔の向きの追従と見分けるため）。顔が見えている間の問いかけには、その顔の表情を書き足す。解析する映像は鏡像にしない（鏡像だと文字が裏返り、OCRが読めない）。そのため、顔の中心xが0.5より左ならrobotの左（`yaw_left`）へ向く。画面のプレビューは鏡像なので、`CameraPanel`は`Detections.front`のとき枠を左右反転して描く。顔が見えている間は、最大の顔の`mouth_open`/`smile`/`brow`を`AutoDemo.expression`で6表情の1つに当てはめ、どのstepでも出力の1行目を`auto expression=<表情> open:N smile:N brow:N turn:N`（百分率）にする。AIが表情を選んだstep以外はその表情をrobotに表示し、どのstepも頭を顔の向きに合わせる。合わせる動きは3sの休みを入れず、向きが前回と同じなら送らない。`turn`は鼻が両目の中点から映像の右へずれると正で、鏡像にしない映像の左はrobotの左なので、`turn`が負（相手が自分の右を向く）ならrobotは左を向き、相手と同じ方向を見る（`TURN_FULL`で`FACE_YAW_MAX`）（閾値は`MOUTH_OPEN`/`SMILE`/`BROW_LOW`、`auto expression=`行と枠の下の数値で実機調整する）。
- Rubyからのoutputのうち、`speak=`で始まる行はSwiftがどのaction呼び出しの後にも走査し、行の残りをTTSでロボットへ話す。Swiftが受け取れるRubyの出力はこの行だけ。
- iOSの`app.rb`は`c.voice`に`StackChan::Controller::Mind.new(timeout_ms: 10_000)`を渡す（AI返答はFoundationModelsで作る）。ロボットは無通信のlinkを15sで切るため、返答は10sで打ち切る。
- `-StackchanBatch "<verb args>;…"`起動時はVM open後に各行を順に呼び、出力各行を`[batch] <line>`、末尾に`[batch] end`を出してexit 0。`vm_call`は呼び出し中にprocess全体のstdout/stderrを取り込むため、batch行はVMの直列queue上で書く（別thread出力は実行中callか`tick`に混ざる）。

## VM Build・Gem一覧・Toolchain

- VM configは`build_config/darwin-stackchan-{ios,watchos}-{sim,device}.rb`（repo内gemはpath指定）。`rake ios:*`/`watchos:*`が`vendor/R2P2-darwin`の`<platform>:app:*`を`APP_DIR`等のenvで呼び、`project.yml`は`${R2P2_DARWIN}`を参照する。
- **`hal-task-darwin`はiOS/watchOS configに入れない**（`bridge/task_hal_ios.c`と二重定義になる）。
- **gembox無し個別列挙の落とし穴**: iOS/watchOS VMはgemboxを使わずgemを1つずつ並べるため、言語拡張gem（`mruby-hash-ext`/`mruby-numeric-ext`/`mruby-method`等）をhost test VMの組に揃える。欠けるとpc suiteは緑なのにVM内で`NoMethodError`になる（`Hash#fetch`、`Integer#odd?`、`method(:name)`）。controllerを変えたら`stackchan-apple-simulator`で`status`まで流す。
- **Swiftly PATH競合**: `ios:*`/`watchos:*`の`lib`はPATHの`swift`で`picoruby-ble` Swift packageをbuildする。`~/.swiftly/bin`がXcodeの`/usr/bin/swift`より先に来ると`unknown argument: '-target-arch-variant'`で落ちる。Xcodeの`swift`が先に来るPATHで流す。
- `<platform>:lib`と`<platform>:device:lib`は同じ`Vendor/lib/libmruby.a`を書く。device build後にSimulator buildする前は必ず`<platform>:lib`を再実行する（別arch archiveでも`BUILD SUCCEEDED`になり起動時dyldで落ちる）。
- Simulator検証は`stackchan-apple-simulator`を使う（`rake ios:run`/`ios:all`は`open -a Simulator`で止まる）。実機（iPhone/Apple Watch）検証と`devicectl`制約は`.claude/skills/stackchan-device-acceptance/references/apple-device.md`を参照する。
