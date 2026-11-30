# picoruby-aw88298

AW88298 class-D amplifier over I2C (0x36) with mu-law playback over I2S.
`play_ulaw` decodes with the `ulaw_decode` AOT kernel (`aot/`) on core 1 through
picoruby-multicore, 40 ms at a time. It writes a piece only while less than
120 ms is queued in the I2S DMA and sleeps with `sleep_ms` otherwise, so other
tasks keep running while a clip plays. It ends with 200 ms of silence.

## Usage

```ruby
amp = AW88298.new(i2c: i2c, i2s: I2S.new(sample_rate: 8000), rate: 8000, volume_db: -3)
amp.init_amp(8000)
Task.new { amp.play_ulaw(ulaw_bytes) }
amp.volume_db = -6
```

`volume_db` is the amplifier volume in dB, from 0 (full, the default) to -96.
The register takes 0.5 dB steps; a value between steps goes to the louder one.
Setting it writes the register at once, also while a clip plays. A value outside
the range raises `ArgumentError`.

`play_ulaw` takes G.711 mu-law bytes and writes signed 16-bit PCM to the I2S.
