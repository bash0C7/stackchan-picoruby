class AW88298
  AW88298_ADDR = 0x36
  AW_RATE_TBL  = [4, 5, 6, 8, 10, 11, 15, 20, 22, 44]
  PIECE_MS = 40
  LEAD_MS  = 120
  TAIL_MS  = 200

  def self.aw88298_reg06(sample_rate)
    rate = (sample_rate + 1102) / 2205
    idx = 0
    last = AW_RATE_TBL.length - 1
    idx += 1 while idx < last && rate > AW_RATE_TBL[idx]
    idx | 0x14C0
  end

  def self.aw88298_init_writes(sample_rate)
    [[0x61, 0x0673], [0x04, 0x4040], [0x05, 0x0008],
     [0x06, aw88298_reg06(sample_rate)], [0x0C, 0x0064]].map do |reg, val|
      [reg, (val >> 8) & 0xFF, val & 0xFF]
    end
  end

  def initialize(i2c:, i2s:, rate: 8000, clock: -> { Machine.uptime_us / 1000 }, nap: ->(ms) { sleep_ms(ms) })
    @i2c = i2c
    @i2s = i2s
    @rate = rate
    @clock = clock
    @nap = nap
    @queued_until = 0
  end
  attr_reader :i2s

  def init_amp(sample_rate)
    self.class.aw88298_init_writes(sample_rate).each do |reg, hi, lo|
      @i2c.write(AW88298_ADDR, reg, hi, lo)
    end
  end

  def play_ulaw(ulaw)
    piece = @rate * PIECE_MS / 1000
    pos = 0
    while pos < ulaw.bytesize
      job = Multicore.spawn(:ulaw_decode, ulaw.byteslice(pos, piece))
      until job.done?
      end
      feed(job.value)
      pos += piece
    end
    silence = "\x00" * (piece * 2)
    left = @rate * TAIL_MS / 1000
    while left > 0
      feed(left < piece ? silence.byteslice(0, left * 2) : silence)
      left -= piece
    end
  end

  private

  def feed(pcm)
    while (ahead = @queued_until - @clock.call) >= LEAD_MS
      @nap.call(ahead - LEAD_MS + 1)
    end
    @i2s.write(pcm)
    now = @clock.call
    @queued_until = (@queued_until > now ? @queued_until : now) + pcm.bytesize / 2 * 1000 / @rate
  end
end
