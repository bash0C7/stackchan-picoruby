class AW88298Test < Picotest::Test
  def test_aw88298_init_writes_8khz_as_big_endian_reg_hi_lo_triples
    seq = AW88298.aw88298_init_writes(8000)
    assert_equal [0x61, 0x06, 0x73], seq[0]
    assert_equal [0x04, 0x40, 0x40], seq[1]
    assert_equal [0x05, 0x00, 0x08], seq[2]
    assert_equal [0x06, 0x14, 0xC0], seq[3]
    assert_equal [0x0C, 0x00, 0x64], seq[4]
  end

  def test_aw88298_reg06_16khz
    assert_equal 0x14C3, AW88298.aw88298_reg06(16000)
  end

  def test_aw88298_reg06_clamps_a_rate_above_the_table_to_the_last_entry
    assert_equal 0x14C9, AW88298.aw88298_reg06(192000)
  end

  def test_init_amp_writes_registers_via_i2c
    i2c = FakeI2C.new
    spk = AW88298.new(i2c: i2c, i2s: I2S.new(sample_rate: 8000))
    spk.init_amp(8000)
    assert_equal 5, i2c.writes.length
    assert_equal [0x36, [0x61, 0x06, 0x73]], i2c.writes[0]
  end

  def speaker(i2c, **opts)
    AW88298.new(i2c: i2c, i2s: I2S.new(sample_rate: 8000), **opts)
  end

  def test_init_amp_writes_the_volume_given_in_db
    i2c = FakeI2C.new
    speaker(i2c, volume_db: -3).init_amp(8000)
    assert_equal [0x36, [0x0C, 0x06, 0x64]], i2c.writes[4]
  end

  def test_volume_db_writes_register_0c_in_half_db_steps
    i2c = FakeI2C.new
    spk = speaker(i2c)
    spk.volume_db = -24
    assert_equal [[0x36, [0x0C, 0x30, 0x64]]], i2c.writes
    assert_equal(-24, spk.volume_db)
  end

  def test_volume_db_truncates_toward_louder_like_esp_codec_dev
    i2c = FakeI2C.new
    speaker(i2c).volume_db = -10.3
    assert_equal [0x36, [0x0C, 0x14, 0x64]], i2c.writes.last
  end

  def test_volume_db_starts_at_0
    assert_equal 0, speaker(FakeI2C.new).volume_db
  end

  def test_volume_db_outside_0_to_minus_96_raises
    spk = speaker(FakeI2C.new)
    assert_raise(ArgumentError) { spk.volume_db = 1 }
    assert_raise(ArgumentError) { spk.volume_db = -97 }
    assert_raise(ArgumentError) { speaker(FakeI2C.new, volume_db: 3) }
  end

  def clip(n)
    s = "\0" * n
    i = 0
    while i < n
      s.setbyte(i, (i * 37) % 256)
      i += 1
    end
    s
  end

  def hex(s)
    s.unpack("H*")[0]
  end

  class PacedClock
    attr_reader :now, :naps

    def initialize
      @now = 0
      @naps = []
    end

    def nap(ms)
      @naps << ms
      @now += ms
    end
  end

  class DmaI2S
    attr_reader :written, :most_queued

    def initialize(clock, rate)
      @clock = clock
      @rate = rate
      @written = []
      @until = 0
      @most_queued = 0
    end

    def write(pcm)
      now = @clock.now
      @until = (@until > now ? @until : now) + pcm.bytesize / 2 * 1000 / @rate
      queued = @until - now
      @most_queued = queued if queued > @most_queued
      @written << pcm
      pcm.bytesize
    end
  end

  def paced(rate = 8000)
    clock = PacedClock.new
    i2s = DmaI2S.new(clock, rate)
    spk = AW88298.new(i2c: FakeI2C.new, i2s: i2s, rate: rate, clock: -> { clock.now }, nap: ->(ms) { clock.nap(ms) })
    [spk, i2s, clock]
  end

  def test_play_ulaw_writes_the_decoded_clip_then_the_silence_tail
    spk, i2s, _clock = paced
    c = clip(1000)
    Multicore.log.clear
    spk.play_ulaw(c)
    assert_equal hex(StackchanAot.ulaw_decode(c) + "\0" * 3200), hex(i2s.written.join)
    assert_equal [320, 320, 320, 40], Multicore.log.map { |e| e[2] }
  end

  def test_play_ulaw_never_queues_more_than_the_dma_holds_and_naps_meanwhile
    spk, i2s, clock = paced
    spk.play_ulaw(clip(8000))
    assert_true i2s.most_queued <= 180
    assert_true clock.naps.size > 0
    assert_true i2s.written.all? { |pcm| pcm.bytesize <= 640 }
  end

  def test_play_ulaw_takes_about_as_long_as_the_clip_lasts
    spk, _i2s, clock = paced
    spk.play_ulaw(clip(8000))
    assert_true clock.now >= 1000
    assert_true clock.now <= 1200
  end
end
