# HANDOFF

What the next session needs to pick the work up. **Current state only.**

Rewritten in place, never appended to. It carries no history: a reader arriving
cold has no reference point for a past state, so "previously" and "as of
<date>" do not belong here. Nothing durable belongs here either — README.md is
what the robot is and does, CLAUDE.md is how to work on it and what has been
measured, work that is not started is an issue, specs and plans live in
`docs/superpowers/`, and reviews and evidence live in the Obsidian vault under
`02_dev_docs/stackchan-picoruby/review/`.

What a build runs is read from where a machine reads it: `acceptance/lock.yml`
for every sha, `Rakefile` and `build_config/esp32-stackchan.rb` for the refs
the build follows.

## Now

`main` carries every dependency on its newest upstream. The dependencies'
work stays on their own branches, not yet merged into those repositories'
`main`:

| Tree | Repository | Branch `main` builds from |
|---|---|---|
| R2P2-ESP32 | bash0C7/R2P2-ESP32 | `claude/latest-deps` (picoruby/R2P2-ESP32 master + the external build config, BLE / I2S links, CoreS3 board) |
| picoruby | bash0C7/picoruby | `claude/port-darwin-linear`, for the firmware and the Apple builds alike: picoruby/picoruby master, then picoruby/picoruby#427, port-darwin's darwin commits, and the firmware commits (disconnect, `Kernel#extern`, picoruby-i2s, boxing-safe helpers, one BLE pump per VM) in a straight line. `port-darwin` has it merged and holds the same tree |
| R2P2-darwin | bash0C7/R2P2-darwin | `claude/latest-deps` (`PICORUBY_REF` is the picoruby branch above) |
| picoruby-ili9342 | bash0C7/picoruby-ili9342 | `claude/latest-deps` |
| picoruby-py32-io-expander | bash0C7/picoruby-py32-io-expander | `main` (unchanged) |
| picoruby-scservo | bash0C7/picoruby-scservo | `main` (unchanged) |
| picoruby-multicore | bash0C7/picoruby-multicore | `claude/latest-deps` |
| picoruby-foundation-model | bash0C7/picoruby-foundation-model | `main` (the Mac VM and the iOS VM) |
| picoruby-vision | bash0C7/picoruby-vision | `main` (the iOS VM only) |
| suppify | bash0C7/suppify | `newlib-runtime-pr-pin` |
| spinel | bash0C7/spinel | the commit suppify's `spinel.pin` names; `newlib-runtime-pr` has since been rebuilt on a newer matz/spinel master, so that commit is no longer on the branch |

The robot carries the firmware pinned in `acceptance/lock.yml`, flashed once by
`acceptance:deploy`; the latest report in `acceptance/results/` is
`verdict: pass` and predates #42 and later. The robot app, the iPhone app and
the Mac daemon run `main`'s tree. The CoreS3 is on `/dev/cu.usbmodem1101`;
on the Mac port it used before, it left USB or stopped answering USB several
times in one evening, and on this port it has not.

The iOS app is built with
`PICORUBY_VISION_GEMDIR=~/dev/src/github.com/bash0C7/picoruby-vision
PICORUBY_FOUNDATION_MODEL_GEMDIR=~/dev/src/github.com/bash0C7/picoruby-foundation-model
bundle exec rake ios:device:lib ios:gen ios:device:build`, then
`xcrun devicectl device install app`. `-StackchanPress` (README) runs a button
sequence on the iPhone and logs it to `Documents/press.log`; `devicectl`
launches it only while the iPhone is unlocked.

The AOT pins stay at the commits the robot passed with. They move at the next
firmware rebuild, when the owner asks for it. `tools/aot/setup.sh` fetches
spinel by sha; the suppify session measured that a fetch by that sha works and
a clone followed by a checkout of it does not.

This Mac holds every tree at those pins and built: `vendor/R2P2-ESP32`
(`r2p2:setup` done), `vendor/R2P2-darwin` with its picoruby refreshed,
`build/aot` (suppify and spinel built, kernels generated), the host picotest
VM, the Mac VM and `~/Applications/StackchanPico.app` (the daemon runs from
`rake pc:up`). Work that needs none of them changed can start from here.

## Next

The robot reboots now and then (#31) with `A stack overflow in task
picoruby_task`, and the backtrace ends in the FreeRTOS overflow hook. Two
captures hold it. One is right after `[application] disconnected`. The other
came with `main`'s app, after 15 minutes with no central connected and no
line logged since the last release; twelve minutes of iPhone use and over
twenty releases before it had left `stack_free` at 3640 bytes. With nothing
connected the robot still blinks every 5 s, polls touch and LEDs every 50 ms,
ticks its link loop every 20 ms, and the scheduler steps GC between tasks.

Catch the overflowing call chain with the CPU halted: OpenOCD
(`board/esp32s3-builtin.cfg`) and `xtensa-esp32s3-elf-gdb` against
`vendor/R2P2-ESP32/build/R2P2-ESP32.elf` with hardware breakpoints on
`vApplicationStackOverflowHook` and `panic_abort`, then `info threads` and
`thread apply all bt` on the hit. `/tmp/stackchan-picoruby-debug/arm-overflow-watch.sh`
on this Mac starts both. Attaching resets the board. The CoreS3's USB
interface sometimes stops answering (the serial monitor waits to reconnect and
OpenOCD fails with `libusb_get_string_descriptor_ascii() failed`); only a
power-cycle with the robot's power button brings it back.

## Going back

1. Check out the branch `baseline/stackchan-20261107`. Every dependency also
   has a `baseline/stackchan-20261107` branch at the commit that baseline pins
   (picoruby has `-firmware` and `-darwin`).
2. On the Mac, `rake acceptance:deploy`: it checks every tree out at the
   `acceptance/lock.yml` shas and flashes that firmware.
3. Apple side: `rake pc:vm_build` and `rake acceptance:darwin` with the same
   `lock.yml`'s `darwin` values.

## Other work

picoruby-ble's `flush_writes` (`ports/esp32/nimble_owner.c`) stops moving
writes to Ruby once the handle at the head of its queue holds
`WRQ_RUBY_PENDING_MAX` (16) of them, so one handle that Ruby never reads stalls
every other handle. The robot no longer gives Service Changed a Ruby CCCD, so
nothing of its own piles up there; the C side is unchanged.

The robot's voice sounded cracked (#38); the amp volume and the iPhone's
Voice gain now set the loudness. Other work that has not been started is in
the issue tracker (`gh issue list`).
