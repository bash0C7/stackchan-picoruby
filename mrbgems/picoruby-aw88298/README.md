# picoruby-aw88298

AW88298 class-D amplifier over I2C (0x36) with mu-law playback over I2S.
`play_ulaw` decodes with the `ulaw_decode` AOT kernel (`aot/`) on core 1 through
picoruby-multicore, 40 ms at a time. It writes a piece only while less than
120 ms is queued in the I2S DMA and sleeps with `sleep_ms` otherwise, so other
tasks keep running while a clip plays. It ends with 200 ms of silence.

## Usage

```ruby
amp = AW88298.new(i2c: i2c, i2s: I2S.new(sample_rate: 8000), rate: 8000)
amp.init_amp(8000)
Task.new { amp.play_ulaw(ulaw_bytes) }
```

`play_ulaw` takes G.711 mu-law bytes and writes signed 16-bit PCM to the I2S.
