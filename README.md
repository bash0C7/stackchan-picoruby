# stackchan-picoruby

A personal port of [Stack-chan](https://github.com/stack-chan/stack-chan) to
[PicoRuby](https://github.com/picoruby/picoruby), running on
[R2P2-ESP32](https://github.com/picoruby/R2P2-ESP32) on the
[M5Stack StackChan AI Desktop Robot (CoreS3)](https://www.switch-science.com/products/11129).
It is a work in progress; APIs, protocols, and the build flow can change.

Stack-chan is a robot for the M5Stack platform, created by Shinya Ishikawa and
the Stack-chan community.

## Acknowledgement

- The [Stack-chan](https://github.com/stack-chan/stack-chan) project by Shinya
  Ishikawa and the community for the hardware design, the face, and the
  concept. The official C++ firmware (referenced read-only as `../StackChan`)
  is the source for pin assignments and cold-boot sequences.
- [PicoRuby](https://github.com/picoruby/picoruby) by
  [@hasumikin](https://github.com/hasumikin) and contributors.
- [R2P2-ESP32](https://github.com/picoruby/R2P2-ESP32) for the ESP32 port.

## Architecture

```
+-----------+     BLE, dRuby pair 6e400004/5          +---------------------+
|  macOS    | <--------------------------------------> |  CoreS3 / R2P2      |
|  iPhone   |                                          |  PicoRuby + mrbgems |
|  Watch    |                                          |  LCD / LED / servo  |
+-----------+                                          |  / BLE / speaker    |
                                                       +---------------------+
```

The CoreS3 is an I/O endpoint. It renders faces, drives the 12-pixel WS2812 RGB
ring, moves the two feedback servos, plays audio through the AW88298 amplifier,
advertises its dRuby service, and listens for control frames.

The controllers — the macOS daemon and the iPhone and Apple Watch apps — are
the orchestrators. They send control frames (face, LED, servo position, audio)
and read the reply lines (an ACK or ERR line plus a detail line).

Every command, reply, head touch and audio clip travels as dRuby over BLE on the
service's characteristic pair (`6e400004` write, `6e400005` notify; the UUIDs sit on the Nordic UART base `6e40xxxx`).
The controller calls the robot's front object; a command is a Hash in the
key-value vocabulary that the FrameParser in the
`mrbgems/picoruby-stackchan-protocol` gem reads, and the reply is the lines
the robot answers with.

Audio is a sequence of dRuby calls: `audio_begin`, `audio_chunk` (2048 bytes
each), `audio_play` with the clip's subtitle, then polling `audio_done`.

## Code layout

`bundle exec rake vendor:setup` fetches the two build trees this repo needs
into `vendor/` (gitignored, never hand-placed):

```
vendor/R2P2-ESP32/    bash0C7/R2P2-ESP32. Device firmware build tree; its own
                      picoruby submodule carries picoruby-ble and picoruby-i2s.
vendor/R2P2-darwin/   bash0C7/R2P2-darwin. Apple platform: builds the Mac
                      PicoRuby VM and the iOS / watchOS apps from this repo's
                      apps/ and build_config/ (vendors its own picoruby). See
                      "macOS side" below.
```

The firmware's gem list is `build_config/esp32-stackchan.rb`; the `r2p2:*`
tasks hand it to R2P2-ESP32 as `R2P2_BUILD_CONFIG`, and R2P2-ESP32's own
default config names no StackChan gem. Three hardware-driver mrbgems (LCD,
PY32 I/O expander, servo) are separate `bash0C7/picoruby-*` repos that config
fetches straight from GitHub (`conf.gem github:`) — no local clone or
vendoring needed for those. The BLE frame protocol gem
(`mrbgems/picoruby-stackchan-protocol`), the AOT kernels and
picoruby-multicore go in as gem dirs; R2P2-ESP32 compiles every listed gem's
`ports/esp32` sources, multicore's ESP32 port among them.

The robot's behaviour is one DSL file; the engine gem does everything else:

```
apps/robot/app.rb    The autostart payload: requires and one
                     `StackChan.robot do |bot| ... end.run` naming the faces,
                     the face index, the head-touch reactions and the blink.
mrbgems/             picoruby-stackchan-robot (the engine: DSL, cold-boot
                     init sequence, BLE peripheral, command dispatcher, face
                     rendering, audio playback, tick loop, dRuby front),
                     picoruby-stackchan-led (WS2812 ring), picoruby-si12t
                     (head touch), picoruby-aw88298 (amp + mu-law playback),
                     picoruby-drb-ble (dRuby over BLE),
                     picoruby-stackchan-controller (the Mac-side engine:
                     `StackChan.controller` DSL, BLE central, link
                     hold/keepalive/reconnect, daemon, CLI, calibration,
                     send builder and error hierarchy, which the Mac loads
                     as source). The device-side gems are prepended to the
                     app by the Rakefile before compiling app.mrb.
apps/mac/app.rb      The Mac's behaviour: one `StackChan.controller do |c|
                     ... end` naming the CLI's actions (face, led, servo,
                     torque, selftest, say, chat), the link hold time
                     and the reply handler.
apps/ios/            The iPhone app: app.rb (one `StackChan.controller`) plus
                     the Swift shell and XcodeGen project.yml.
apps/watchos/        The Apple Watch app, laid out the same way.
aot/kernels/         Ruby compiled ahead of time (spinel -> suppify) into the
                     firmware: mu-law decode on core 1, glyph expansion on
                     core 0. See aot/README.md.
build_config/        picoruby build configs: the firmware
                     (esp32-stackchan.rb), the host test VM, the Mac VM and
                     the iOS / watchOS VMs.

pc/stackchan-pico/         Launchd and process glue for the macOS side: the
                           `stackchan` wrapper, the boot files, the fake BLE
                           radio and the app bundle's plist. See
                           pc/stackchan-pico/README.md.
pc/sidecar/                The AI/voice sidecar: a second process on the Mac
                           VM that the daemon calls over picoruby-drb for a
                           chat reply (Apple Foundation Models through
                           picoruby-foundation-model) and for speech (`say`
                           to mu-law).

test/                      Host tests (picotest on a host PicoRuby VM, reusing
                           vendor/R2P2-ESP32's own picoruby submodule).
test-host/                 CRuby tests for the code rake runs: the Rakefile,
                           lib/ and acceptance/.
acceptance/                The pre-merge device check: lock.yml pins the one
                           firmware, runner.rb and ops.rb drive it, results/
                           holds the reports.
tools/                     The dependency guard, the push and device hooks and
                           the AOT setup script.
lib/                       Ruby the Rakefile uses: the picomodem uploader
                           (lib/deploy/), board and lock lookup, QEMU gate,
                           flash identity and the launchd lifecycle.
Rakefile                   build, flash, deploy, vendor fetch, and BLE smoke
                           task wrappers.
```

Host tests run the device-side logic on a host PicoRuby VM through picotest.
The device suite loads the robot gem (all but its `< BLE` peripheral) with
fakes for the display, LEDs, servos and touch, and evaluates
`apps/robot/app.rb` with its requires stripped and `Robot#run` stubbed, so the
app's handlers are exercised without the device. The pc suite loads the
controller gem's mrblib and `apps/mac/app.rb` as they are, against a `BLE`
stub, `FakeRadio` (which can drop the link and refuse connects) and
`FakeRobotRadio`, with an injected clock. Device interaction (build, flash, deploy, capture) goes through the
`stackchan-device-*` skills, which wrap the `r2p2:*` Rakefile tasks.

## Setting up a new machine

Prerequisites are listed under "Development environment" below; install those
first. Nothing here needs hand-placed sibling clones — every dependency is
either fetched by a rake task or pulled from GitHub at build time.

```bash
git clone https://github.com/bash0C7/stackchan-picoruby.git
cd stackchan-picoruby
bundle install
bundle exec rake vendor:setup          # clone both build trees and the picoruby
                                       # each one builds from (several GB, slow)
```

### Device (ESP32-S3)

```bash
bundle exec rake r2p2:setup            # 10-20 min; first time, and after a target switch
bundle exec rake r2p2:build_flash_appmrb SRC=apps/robot/app.rb
```

`r2p2:setup` rebuilds the host mruby and runs `idf.py set-target esp32s3`.
Skipping it leaves the target at the default `esp32`, which fails to link with an
IRAM overflow. The second command builds the firmware and bakes
`apps/robot/app.rb` into the littlefs storage partition as `/home/app.mrb`, so
the robot autostarts it. Both need the CoreS3 attached over USB-C.

Every task that flashes firmware first boots the same tree under QEMU
(`r2p2:qemu_check`) and refuses to flash on a FAIL. The gate runs
`rake qemu:setup`, which downloads the pinned QEMU into `build/qemu/`; on macOS
that QEMU needs `brew install libgcrypt glib pixman sdl2 libslirp`.

Every task that opens the serial port finds the CoreS3 by its USB serial number,
not by port name: port names follow the USB socket, and every ESP32-S3 enumerates
under the same product name. Put the CoreS3's serial in `.stackchan-usb-serial`
(gitignored) or `STACKCHAN_USB_SERIAL`; `rake r2p2:boards` lists the boards on USB
without opening any port. With several ESP32-S3 boards attached and no serial
set, the tasks stop rather than pick one. They also take the
`~/.cache/r2p2-device-locks/esp32.lock` that
[R2P2-dev-harness](https://github.com/bash0C7/R2P2-dev-harness) takes, so
sessions driving boards from either repository wait for each other.

Day-to-day iteration on the application alone does not reflash the firmware — use
the `/stackchan-device-iterate` skill, which uploads only `app.mrb`.

### macOS side

The Mac VM (`build_config/darwin-stackchan-pc.rb`) carries no StackChan code;
the daemon, the CLI and the sidecar load it from this checkout. It is built,
then wrapped in an app bundle, because macOS grants CoreBluetooth through TCC
to a bundle identity:

```bash
bundle exec rake pc:vm_build           # vendor/R2P2-darwin/build/host/bin/picoruby
bundle exec rake pc:app_bundle         # -> ~/Applications/StackchanPico.app (STACKCHAN_PICORUBY_APP= elsewhere)
bundle exec rake pc:up                 # start the backends under launchd
pc/stackchan-pico/bin/stackchan status
pc/stackchan-pico/bin/stackchan face joy
```

Re-run `pc:app_bundle` after every `pc:vm_build`: it copies the new VM into the
bundle and signs it ad hoc with the designated requirement
`identifier "com.bash0c7.stackchanpico"`, which is what the TCC grant follows.
`pc:up` runs the daemon as a LaunchAgent whose program is the binary inside
that bundle, so it uses the bundle's grant; the same binary started from a
shell runs under the terminal app's grant instead.

`pc:up` (re)creates two launchd jobs and succeeds once the daemon answers
`status` with `connects` of at least 1; a `link=busy` answer fails it unless
`ALLOW_BUSY=1`. Its env, baked into the plists it writes:

| Env | Meaning |
|---|---|
| `STUB=1` | the sidecar answers `stub返答:<prompt>` and silence, without Foundation Models or `say` |
| `BLE_FAKE=1` | the daemon uses `pc/stackchan-pico/app/fake_ble.rb` instead of the radio |
| `ALLOW_BUSY=1` | accept a daemon whose robot is held by another controller or unreachable |
| `PREFIX=` | advertised name prefix to look for (default `StackChan`) |
| `STACKCHAN_PORT=` | daemon port (default 8787); `bin/stackchan` reads the same variable |
| `STACKCHAN_SIDECAR_PORT=` | sidecar port (default 8788) |
| `STACKCHAN_LOGDIR=` | `daemon.log`, `sidecar.log` and the sidecar's work files (default `/tmp/stackchan-pico`) |
| `STACKCHAN_PICORUBY_APP=` | the app bundle (default `~/Applications/StackchanPico.app`) |
| `NS=` | launchd label namespace, for a second pair of jobs |

`bundle exec rake pc:down` boots both jobs out and removes their plists.

The iPhone and Apple Watch apps are `apps/ios` and `apps/watchos`: one
`App = StackChan.controller do |c| … end` each, one button per action. They
build on a Mac with Xcode and XcodeGen through `vendor/R2P2-darwin`:

```bash
bundle exec rake ios:lib ios:gen ios:build   # Simulator build
bundle exec rake ios:device:all        # the connected iPhone (DEVELOPMENT_TEAM in apps/ios/project.yml)
bundle exec rake watchos:device:all    # the connected Apple Watch
```

`rake ios:run` (and so `ios:all`) stops at `open -a Simulator`. To build and
start an app in the Simulator, use the `stackchan-apple-simulator` skill: rake
makes the VM and the Xcode project, and Xcode MCP (`.mcp.json`) builds, starts
the app with `-StackchanBatch "actions"` and reads its console.
Device builds are signed and need a valid Apple Development certificate.

Both apps have an automatic mode: the app calls `auto_start` once, `auto_step`
about every 1.5 seconds, and `auto_stop` at the end. Each step sets the LEDs and
the face from fixed cycles and moves the head to the next pose; the head moves
again only after 3 seconds of rest. On the iPhone every fifth step asks Apple
Intelligence (Foundation Models) for a reply instead — to a head touch if there
was one, else to the next fixed question — and the reply is spoken through the
robot. On the iPhone the model also picks the robot's face with each reply.

The iPhone app also has a `React` mode (`react_start`, `react_step`,
`react_stop`), which watches the front camera (picoruby-vision) instead of
cycling. New text held up to the camera is corrected by the model, shown on the
robot and becomes the question, and a face appearing in front of an empty
camera gets a greeting; these come at most once every 20 seconds. While a face
is in view, the robot copies its expression (smile, joy, surprised, sad, angry
or neutral, from the mouth and brow shape) and turns its head the way the face
is turned, without the 3-second rest: when the person looks to their right, the
robot looks to its left, so both look the same way. This is the only thing that
moves the head in React; greetings, text and replies do not. Stand the iPhone
upright next to the robot, its front camera facing the same way as the robot.
Every fifth step talks with
the model while a face is in view, and the question carries that face's
expression. With no face in view the robot stays still. The first line of each
step's output names the matched expression with its mouth, brow and turn
numbers (`auto expression=smile open:10 smile:6 brow:10 turn:-20`). While React
runs, the app shows the camera with a box on each face and each recognized
line, next to the output. The iPhone app also has a
`Chat` button: it sends the text field to the model and the robot shows and
speaks the reply. A button does not wait for the one before it: while the model thinks
about a chat, the face, LED and head buttons still move the robot. A pressed
button stays greyed until its action is done and its reply has been spoken,
and Speak stays greyed while any action or speech is under way. Speech on the
iPhone is spoken one line at a time, in the order it was asked for.

Launched with `-StackchanBatch "connect;face joy"` an app runs those actions,
prints each output line as `[batch] <line>`, then `[batch] end`, and exits.
Launched with `-StackchanPress "connect;speak こんにちは;wait 1;chat 元気？"` the
iPhone app presses those buttons in that order (`wait` pauses for seconds) and
writes each call to the VM and its result, with a timestamp, to
`Documents/press.log` in its container:

```sh
xcrun devicectl device process launch --terminate-existing --device <udid> -- com.bash0c7.picoruby.Stackchan -StackchanPress "connect;speak こんにちは;wait 1;chat 元気？"
xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.bash0c7.picoruby.Stackchan --source Documents/press.log --destination press.log
```
`rake acceptance:darwin` builds both apps for the device, runs the iPhone app
that way against the robot, and hands the robot Mac → iPhone → Mac. It is
optional: the verdict does not need it. The Apple Watch app is driven by hand
or in the Simulator: a watch nobody has woken does not run an app in the
foreground, and the Mac cannot wake it.

### Tests

```bash
bundle exec rake picotest:build        # host picoruby VM from build_config/picoruby-test.rb
bundle exec rake test                  # rigor:check, then picotest: device / pc / sidecar / aot suites and each gem's own
SUITE=pc FILTER=central bundle exec rake test   # one suite, test files whose name contains FILTER
bundle exec rake test:host             # the code rake runs (test-host/)
```

`rake test` reads the source of `picoruby-scservo`, which is fetched from GitHub at
firmware-build time rather than vendored here. It finds it in the firmware build tree, so run a device
build once first, or point `SCSERVO_RB` at your own clone of `picoruby-scservo`.

The test VM builds as `host-picotest` and the firmware's own host tools build as
`host`, so a firmware build cannot reach it. They are separate because mruby
does not treat MRUBY_CONFIG as a dependency of objects it has already built:
with one build directory, whichever config ran last keeps what the other
left, and every suite fails with `uninitialized constant Picotest`.

### Optional

`bash0C7/rb-corebluetooth-mac` gives a Bash-callable BLE central for ad-hoc
BLE debugging. It needs `bundle install && bundle exec rake compile` in its own
checkout before first use, and again after any Ruby ABI change.

## Quickstart (macOS side)

```
stackchan <verb>  (pc/stackchan-pico/bin/stackchan)
   │ picoruby-drb TCP :8787
   ▼
daemon  ── BLE central, dRuby over BLE ──▶ StackChan
   │ picoruby-drb TCP :8788
   ▼
sidecar ── Apple Foundation Models (chat reply)
        └─ say → 8 kHz WAV → mu-law (speech)
```

The daemon and the sidecar are two launchd jobs on the Mac VM. The daemon
serves the action table of `apps/mac/app.rb` through the controller gem
(`mrbgems/picoruby-stackchan-controller`) and owns the BLE link. The sidecar
(`pc/sidecar`) returns data only: `respond(prompt, ctx)` asks one
`FoundationModel::Session` (picoruby-foundation-model, the persona as its
instructions) and returns the reply or nil after 60 s; `synthesize(text, gain,
rate)` runs `say` (also cut at 60 s) and returns mu-law or nil.

`stackchan` only attaches to the running daemon. Its verbs are the actions
declared in `apps/mac/app.rb` plus the built-ins `connect`, `status`,
`calibrate`, `amp_volume`, `voice_gain`, `remote` and `touch`; `stackchan` with no verb
lists them, which needs the daemon running:

```bash
bundle exec rake pc:up                                   # (re)start the backends under launchd
pc/stackchan-pico/bin/stackchan connect                  # explicit: bring the link up
pc/stackchan-pico/bin/stackchan status                   # one key=value line: link=held connects=1 ...
pc/stackchan-pico/bin/stackchan face joy                 # neutral / smile / joy / surprised / sad / angry
pc/stackchan-pico/bin/stackchan led both red solid       # side: left|right|both, mode: solid|blink|breathing|off
pc/stackchan-pico/bin/stackchan servo --yaw-left 50 --pitch-up 30 --time 500
pc/stackchan-pico/bin/stackchan torque on                # off lets you move the head by hand
pc/stackchan-pico/bin/stackchan say "ぼくスタックチャンだよ"   # speaks + shows subtitle on LCD (first 19 chars)
pc/stackchan-pico/bin/stackchan chat "おはよう"          # Apple Foundation Model reply + face + subtitle
pc/stackchan-pico/bin/stackchan amp_volume -6            # robot amp volume in dB (0 to -96); down / up move 3 dB
pc/stackchan-pico/bin/stackchan voice_gain 0.04          # sample gain for speech synthesized on the Mac (0 to 1)
pc/stackchan-pico/bin/stackchan touch listen --count 1 --timeout 30   # prints `touch zone=0 (back)` per tap
pc/stackchan-pico/bin/stackchan calibrate --align-only   # torque off → operator aligns forward → torque on
```

`status` prints one line of `key=value` pairs: `link` (`released`, `held`,
`quiet` or `busy`), `connects`, `releases`, `last_connect_ms`, `hold_ms`,
`ble_connected`, `last_face`, `last_action`, `host`, `port`.

Exit codes: 0 done, 1 error or unknown verb, 6 calibration needed, 7 verify
fail or calibration aborted, 8 busy (`busy: robot is held by another
controller or unreachable`). With the backends down every verb prints how to
start them and exits 1, except `status`, which exits 0. A verb has no time
limit, so against a wedged daemon it hangs.

launchd restarts the daemon only after an abnormal exit (`KeepAlive`); `pc:down`
stops the backends.

The link is held only while it is in use:

- `released`: no link. The next action connects first (scan, connect,
  discover, subscribe) and the link becomes `held`.
- `held`: every 1 s the daemon calls the robot's `touches` as a keepalive, and
  the zones it returns are the head-touch notifications. `touch listen`
  polling counts as use.
- `quiet`: `c.hold` ms (10 s in `apps/mac/app.rb`) after the last action the
  keepalive stops. The robot releases the link 15 s after the last frame it
  received; an action before that uses the link as it is. The darwin central
  cannot close a GAP connection, so this release is how a link ends.
- A disconnect sets the link back to `released`, and an action that handed
  the link back while it waited (chat on the sidecar) stops with
  `LinkChanged` rather than continuing on a new link.
- `busy`: the connect found nothing — another central (a second Mac process,
  the iOS app) holds the robot, which does not advertise meanwhile, or it is
  out of reach. The verb exits 8; the next action tries again.
- An ACK timeout on a link that is still up fails that verb and keeps the
  link.

### Touch reactions

Head-touch reactions are on-device — the robot polls the Si12T sensor every
50 ms from its 20 ms link loop and updates the face + LED locally the moment a
rising edge fires (no PC round-trip, no perceptible lag even when the BLE
link is idle). Per zone:

| Zone | Face | LED |
|---|---|---|
| 0 | Surprised | both halves, green (300ms pulse) |
| 1 | Angry | right half, red (300ms pulse) |
| 2 | Sad | left half, blue (300ms pulse) |

The robot queues each touch and the controller collects the queue with its
keepalive, about once a second, so `touch listen` is the
right verb when you want a CLI side-effect (printing events) on top of the
on-device visual feedback. It prints `touch zone=N (back|right|left)` per
tap, exits 0 after `--count` taps, and exits 1 on `--timeout` seconds or when
the link is released.

### Calibration

```bash
pc/stackchan-pico/bin/stackchan calibrate --align-only   # daily startup: torque off → align forward → torque on
pc/stackchan-pico/bin/stackchan calibrate --samples 5 --format ruby   # full 5-pose anchor recal, prints constants
```

## Capabilities

| Subsystem | State | Notes |
|---|---|---|
| Faces (Neutral, Smile, Joy, Surprised, Sad, Angry) | yes | photo-derived geometry |
| Closed face | yes | torque-off idle indicator, not an emotion |
| Eye-blink animation | yes | eye-only redraw |
| WS2812 LED ring (12 px) | yes | solid, blink, breathing, off, per side |
| Servo control (yaw, pitch) | yes | normalized YL/YR/PU protocol, BLE calibration CLI |
| BLE control (dRuby service) | yes | dRuby over BLE for commands, replies, touch and audio, 20 ms link loop |
| Speaker (AW88298 over I2S) | yes | mu-law audio sent from macOS as dRuby calls over BLE |
| Microphone | no | planned |
| IMU (BMI270 + BMM150) | no | planned |
| 3-zone head touch (Si12T) | yes | on-device face + LED pulse per tap, polled by the controller over dRuby |
| WiFi, HTTP, MQTT, WebSocket | no | gems available, wiring pending |
| Camera (GC0308) | no | deferred |
| NFC | no | deferred |

## Known issues

- The picoruby task has about 2 KB of its 8 KB stack left after startup.
  Drawing a face takes it to about 900 B: the ILI9342 primitives call
  `SPI#write` and `GPIO#write` through `mrb_funcall` down into the ESP-IDF SPI
  driver, and the reading varies by an interrupt frame (about 144 B). The
  acceptance floor is 512 B, room for a few interrupt frames. One raise and
  rescue takes about 1.8 KB, so an error that reaches one of the
  `rescue => e` handlers (dispatcher, touch poll, periodic handlers, a dRuby
  handler) can overflow the task. Raising `PICORB_TASK_STACK_SIZE` is the
  remedy; it is a firmware change. (#22)
- Discovery on the Mac takes about 10 s of the 15 s connect budget
  (`Central::CONNECT_TIMEOUT_MS`), so a reconnect can come back `busy` (exit 8)
  when discovery runs out before both CCCDs are found. (#19)
- The robot's GATT table ends with Service Changed, but whether that stops
  the Mac from reusing an old table has not been tried on the robot; until it
  has, `sudo pkill bluetoothd` after a table change. (#19)
- `rake ios:run` (and so `ios:all`) stops at `open -a Simulator` and never
  installs or launches the app.
- There is no retry path: `StackChan::Controller::Central` raises `TimeoutError` on an ACK
  timeout and the CLI command fails rather than the frame being resent once.
  This is a gap in the code, not an observed symptom; it has no effect until a
  frame is actually dropped.
- A client that hangs up mid-call is dropped, not fatal: the daemon's sockets
  carry `SO_NOSIGPIPE` (inherited from the listening socket), so the write to
  the gone peer fails with EPIPE and the dRuby server logs
  `DRb reply not delivered` and keeps accepting. The PicoRuby VM still cannot
  trap SIGPIPE itself (`Signal.list` carries no `PIPE`), so this relies on
  the socket layer. `rake pc:up` checks the port by asking the kernel who is
  listening, not by connecting.

## Audio path

macOS synthesizes speech with `say`, converts 8 kHz mono PCM to G.711 mu-law,
and sends it to the robot as dRuby calls over BLE.

The PC side calls `audio_begin(N)` (N = mu-law byte count), sends the bytes with
`audio_chunk` in 2048-byte calls, and calls `audio_play(text)`, which reserves the
playback and returns. On its next link-loop tick the robot starts a task that
plays the buffer, and the link loop keeps answering dRuby calls and moving the
head while it plays. The robot draws `text`, the clip's subtitle, as that clip
starts. A clip that arrives during playback plays after the
current one; only the newest waiting clip is kept, with its subtitle. The PC waits `N / 8` ms plus 1 s, then
asks `audio_done` every 500 ms until it answers true, for at most
`3300 + N × 6 / 5` ms clamped to 30-180 s.

The AW88298 Class-D amplifier requires its boost rail (SY7088, via AW9523) and
its 1.8 V digital rail (AXP2101 ALDO1) powered at cold-boot. The I2S link uses
BCLK on GPIO34, WS on GPIO33, and data-out on GPIO13 with no MCLK.

Two settings set the loudness:

- **Sample gain**, on the controller: the factor applied to the samples before
  mu-law encoding. On the Mac it is `voice_gain` (`stackchan voice_gain 0.04`,
  `say --gain`; the sidecar default is 0.05). On the iPhone it is the
  `Voice gain` slider (0.07 until changed).
- **Amp volume**, on the robot: the AW88298 volume register in dB, from 0 (full)
  to -96, in 0.5 dB steps. `bot.speaker volume_db: -3` in `apps/robot/app.rb`
  sets it at boot. `stackchan amp_volume -6`, `amp_volume down` and
  `amp_volume up` (3 dB steps), and the `Amp volume −`/`Amp volume +` buttons on
  the iPhone and the Apple Watch change it until the next boot.

On the Mac nothing clips digitally at any sample gain up to 1: `say` peaks
around 19900 of full scale, and neither the resample nor the mu-law encode
reaches the rails. Audible break-up there means the speaker is being overdriven,
and the fix is to turn the amp volume down.

## Hardware

[M5Stack StackChan AI Desktop Robot (Switch Science 11129)](https://www.switch-science.com/products/11129):

- SoC: ESP32-S3 dual-core LX7 at 240MHz, 16MB Flash, 8MB Quad PSRAM
- LCD: 2.0" IPS 320x240 (ILI9342)
- LEDs: 12 WS2812 RGB
- PMIC: AXP2101
- IO expanders: AW9523 and PY32
- Audio: AW88298 Class-D amplifier, 1W speaker
- BLE 5.0 LE (NimBLE ESP32 port)

## Development environment

macOS only. The Rakefile assumes macOS paths and the macOS
[`serialport`](https://github.com/larskanis/ruby-serialport) gem. It needs
Xcode with the Swift toolchain (for the `picoruby-ble` Darwin port used by
`pc/stackchan-pico`'s BLE central), esp-idf v5.4 at `~/esp/esp-idf`, Ruby
4.0+, Bundler, and for the QEMU gate in front of every flash
`brew install libgcrypt glib pixman sdl2 libslirp`. Building and controlling
the device fetches its build trees on demand via `bundle exec rake
vendor:setup` (see "Code layout" above) rather than requiring hand-placed
sibling clones.

## Dependencies

Everything below is fetched on demand — no hand-placed sibling clones needed.
Repo/ref pins are the single source of truth for what a build actually runs;
this table exists so that fact doesn't have to be re-derived from Rakefiles
and build_configs each time.

| Repo | Role | Ref and sha live in |
|---|---|---|
| [bash0C7/R2P2-ESP32](https://github.com/bash0C7/R2P2-ESP32) | ESP32 device firmware build tree | `Rakefile` (`R2P2_ESP32_REPO`/`R2P2_ESP32_REF`), sha in `acceptance/lock.yml` |
| [bash0C7/R2P2-darwin](https://github.com/bash0C7/R2P2-darwin) | Apple platform: Mac PicoRuby VM, iOS / watchOS app builds | `Rakefile` (`R2P2_DARWIN_REPO`/`R2P2_DARWIN_REF`), sha in `acceptance/lock.yml` |
| [bash0C7/picoruby](https://github.com/bash0C7/picoruby) | PicoRuby itself, device side | R2P2-ESP32's `components/picoruby-esp32/picoruby` submodule pin |
| [bash0C7/picoruby](https://github.com/bash0C7/picoruby) | PicoRuby itself, Apple side (BLE + mbedtls + io-console + machine darwin ports) | R2P2-darwin's own `rake setup`, sha in `acceptance/lock.yml` |
| [bash0C7/picoruby-ili9342](https://github.com/bash0C7/picoruby-ili9342) | LCD driver, drawing primitives in C | `build_config/esp32-stackchan.rb` |
| [bash0C7/picoruby-py32-io-expander](https://github.com/bash0C7/picoruby-py32-io-expander) | PY32 I/O expander driver | same build_config |
| [bash0C7/picoruby-scservo](https://github.com/bash0C7/picoruby-scservo) | Servo driver | same build_config |
| [bash0C7/picoruby-foundation-model](https://github.com/bash0C7/picoruby-foundation-model) | Apple Foundation Models for the sidecar's and the iPhone app's chat replies | `build_config/darwin-stackchan-pc.rb`, sha in `acceptance/lock.yml`; `rake vendor:foundation_model:setup` for iOS |
| [bash0C7/picoruby-vision](https://github.com/bash0C7/picoruby-vision) | Apple Vision faces and text from the iPhone's front camera | `rake vendor:vision:setup` (`PICORUBY_VISION_REPO`/`REF`/`GEMDIR`) |
| [bash0C7/suppify](https://github.com/bash0C7/suppify) | Turns the AOT kernels into one mrbgem | `aot/suppify.pin` (`rake aot:setup`) |
| [bash0C7/spinel](https://github.com/bash0C7/spinel) | Ruby-to-C compiler behind the AOT kernels | suppify's `spinel.pin` |
| [bash0C7/picoruby-multicore](https://github.com/bash0C7/picoruby-multicore) | Runs a kernel on core 1 | `aot/multicore.pin` |

The WS2812, Si12T, AW88298 and dRuby-over-BLE gems are mrbgems in this
repo's `mrbgems/` bundled into `app.mrb` at compile time. The BLE frame
protocol gem (`mrbgems/picoruby-stackchan-protocol`, `FrameParser` /
`FrameCodec` / `FrameText`) is also in this repo, but is instead a gem dir
in `build_config/esp32-stackchan.rb`.

### Staying reproducible

Two of those pins can be satisfied on one disk and nowhere else. A submodule sha
becomes fetchable only when someone pushes a branch containing it, and committing
the pointer says nothing about whether that happened; a gem `branch:` disappears
when its pull request is merged with "delete branch". Either one leaves a tree
that builds here forever and stops a fresh clone dead.

`tools/check_deps_pushed.sh` asks both questions, counting only URLs whose host is
github.com — the clones on this machine sit under `~/dev/src/github.com/...`, so a
remote naming another directory on this disk spells the string while proving
nothing. It walks every pin, including the ones inside picoruby, and resolves the
build trees through the main checkout so it answers the same from a worktree.

It also reads the vendored trees themselves, because a tree can disagree with its
own configuration in two more ways. A submodule checked out somewhere other than
the sha its parent pins means the firmware on the bench is nobody else's build —
the state you are in mid-way through switching a lineage. And a `conf.gem` clone
under `build/repos` is fetched once and never pulled, so a ref that resolves on
GitHub says nothing about the commit the build actually compiles. Both fail.

Uncommitted edits in a vendored tree fail too: everything under `vendor/` is a
copy of someone else's work, so an edit there is code no clone can get, which is
a worse version of the unpushed pin since there is no commit at all. Two things
are named rather than failed — untracked leftovers from switching lineages, and
a file a committed patch is applied to at build time, which a fresh clone
reproduces on its own.

It runs in two places. Before a push Claude Code makes, `tools/hooks/pre_push_guard.sh`
— a PreToolUse hook in `.claude/settings.json`, not a git hook — runs it in
`--pins-only` mode and refuses the push if a pin would not survive. Publishing a
pin is itself a push, so that one command gets through by saying so:
`STACKCHAN_DEPS_GUARD=off git -C … push …`. And
`.github/workflows/deps.yml` clones the firmware tree from nothing on every push to
main, on every pull request, weekly and on demand, running the whole script,
which catches a ref that rots while nobody is looking.

`.github/workflows/firmware.yml` answers the larger question the dependency
check cannot: it builds the firmware in `espressif/idf:v5.4.2` from a fresh
clone, boots it under the QEMU gate and runs both suites, so "it works on
another machine" is measured rather than assumed. It does not flash and there
is no CoreS3 on a runner, so the bench is still the only thing that can say
whether the robot moves. A full esp-idf build is tens of minutes, so it runs
weekly and on demand rather than per push.

`test-host/deps_guard_test.rb` builds git fixtures that are broken in each of
those ways and asserts the guard says so.

## Related repositories

### [R2P2-ESP32 fork](https://github.com/bash0C7/R2P2-ESP32)

Adds on top of upstream:

- `sdkconfigs/cores3`: CoreS3 SoC overlay (Quad PSRAM 8MB, 16MB Flash,
  USB-Serial-JTAG console).
- `sdkconfigs/bt_nimble`: BLE enablement with the ROM coex hook disabled, which
  avoids a `LoadProhibited` panic in `coex_schm_lock` on BLE-only builds with
  IDF v5.4 and ESP32-S3.
- `R2P2_BUILD_CONFIG` names an external picoruby build config in place of
  `build_config/xtensa-esp-picoruby.rb`. The component links `bt` and
  `esp_driver_i2s` for the ESP32 ports of `picoruby-ble` and `picoruby-i2s`.
- A 16 MB flash with a 4 MB factory partition (storage at `0x410000`);
  `rake flash_storage` writes `storage.bin` where the partition table puts it.
- Points its `components/picoruby-esp32/picoruby` submodule at the picoruby
  fork's firmware line below.

### [picoruby fork](https://github.com/bash0C7/picoruby)

BLE support (`mrbgems/picoruby-ble/`), on two lines:

- The firmware line (the R2P2-ESP32 submodule pin) — upstream master with the ESP32
  (NimBLE) port of upstream PR [#427](https://github.com/picoruby/picoruby/pull/427)
  merged, a peripheral that can drop its central, optional gems loaded through
  `Kernel#extern`, and `picoruby-i2s`.
- The Apple line (what R2P2-darwin fetches) — the macOS (CoreBluetooth) central/peripheral port used by
  `pc/stackchan-pico`'s BLE central and `vendor/R2P2-darwin`. The central
  role can receive a GAP disconnect but has no call to initiate one. The port itself gives back a connection the decoder
  abandoned: a
  connect still pending when a scan ends, and whatever is still held when
  the next scan starts. An ACK timeout on a live link does not drop the
  link; the robot frees it `release_after` (15 s in `apps/robot/app.rb`)
  after the central arrived or last spoke.

### [rb-corebluetooth-mac](https://github.com/bash0C7/rb-corebluetooth-mac)

A macOS CoreBluetooth binding for Ruby, used for BLE dev/debug tooling.
The operational PC-side BLE transport is the
native `picoruby-ble` darwin port used by `pc/stackchan-pico`.

## License

MIT, see [LICENSE](./LICENSE).

## See also

- [Stack-chan official repository](https://github.com/stack-chan/stack-chan)
- [PicoRuby](https://github.com/picoruby/picoruby)
- [R2P2-ESP32](https://github.com/picoruby/R2P2-ESP32)
