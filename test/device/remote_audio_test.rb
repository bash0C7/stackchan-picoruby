class RemoteAudioTest < Picotest::Test
  PASSES = 10

  class HeldSpeaker
    attr_reader :played
    attr_accessor :volume_db

    def initialize
      @played = []
      @gate = nil
    end

    def hold
      @gate = Task::Queue.new
    end

    def release
      gate = @gate
      @gate = nil
      gate.push(true)
    end

    def play_ulaw(clip)
      @played << clip
      gate = @gate
      gate.pop if gate
    end
  end

  class DrawnText
    attr_reader :drawn

    def initialize
      @drawn = []
    end

    def handle_to(pairs, _out)
      @drawn << pairs["text"] if pairs.key?("text")
    end
  end

  def setup
    @speaker = HeldSpeaker.new
    @screen = DrawnText.new
    @remote = StackChan::Robot::Remote.new(@screen, speaker: @speaker)
  end

  def settle
    i = 0
    while i < PASSES
      Task.pass
      i += 1
    end
  end

  def send_clip(bytes, text = nil)
    @remote.audio_begin(bytes.bytesize)
    @remote.audio_chunk(bytes)
    @remote.audio_play(text)
  end

  def test_a_subtitle_sent_with_a_clip_is_drawn_when_that_clip_starts
    @speaker.hold
    send_clip("first", "いち")
    assert_equal [], @screen.drawn
    @remote.perform_audio_play
    assert_equal ["いち"], @screen.drawn
    settle
    send_clip("second", "に")
    @remote.perform_audio_play
    settle
    assert_equal ["いち"], @screen.drawn
    @speaker.release
    settle
    @remote.perform_audio_play
    assert_equal ["いち", "に"], @screen.drawn
  end

  def test_the_subtitle_of_a_replaced_clip_is_not_drawn
    @speaker.hold
    send_clip("first", "いち")
    @remote.perform_audio_play
    settle
    send_clip("second", "に")
    send_clip("third", "さん")
    @speaker.release
    settle
    @remote.perform_audio_play
    assert_equal ["いち", "さん"], @screen.drawn
  end

  def test_played_clips_leave_no_task_behind
    GC.start
    before = ObjectSpace.count_objects[:T_DATA]
    i = 0
    while i < 20
      send_clip("clip#{i}")
      @remote.perform_audio_play
      settle
      @remote.perform_audio_play
      i += 1
    end
    GC.start
    assert_true ObjectSpace.count_objects[:T_DATA] - before <= 1
    assert_true @remote.audio_done
  end

  def test_a_clip_without_a_subtitle_draws_nothing
    send_clip("ab")
    @remote.perform_audio_play
    assert_equal [], @screen.drawn
  end

  def test_the_tick_starts_playback_and_returns_while_the_clip_plays
    @speaker.hold
    send_clip("ab")
    assert_true @remote.perform_audio_play
    settle
    assert_equal ["ab"], @speaker.played
    assert_true @remote.perform_audio_play
    assert_false @remote.audio_done
    @speaker.release
    settle
    assert_false @remote.perform_audio_play
    assert_true @remote.audio_done
  end

  def test_a_clip_that_arrives_while_another_plays_follows_it
    @speaker.hold
    send_clip("first")
    @remote.perform_audio_play
    settle
    send_clip("second")
    assert_true @remote.perform_audio_play
    settle
    assert_equal ["first"], @speaker.played
    assert_false @remote.audio_done
    @speaker.release
    settle
    @remote.perform_audio_play
    settle
    assert_equal ["first", "second"], @speaker.played
    assert_true @remote.audio_done
  end

  def test_amp_volume_sets_the_speaker_volume_and_answers_it
    assert_equal(-6, @remote.amp_volume(-6))
    assert_equal(-6, @speaker.volume_db)
    assert_equal(-6, @remote.amp_volume)
  end

  def test_amp_volume_is_exposed_over_druby
    assert_true @remote.exposed.include?(:amp_volume)
  end

  def test_amp_volume_without_a_speaker_is_nil
    assert_nil StackChan::Robot::Remote.new(nil).amp_volume(-6)
  end

  def test_of_two_clips_waiting_only_the_newer_one_plays
    @speaker.hold
    send_clip("first")
    @remote.perform_audio_play
    settle
    send_clip("second")
    send_clip("third")
    @speaker.release
    settle
    @remote.perform_audio_play
    settle
    assert_equal ["first", "third"], @speaker.played
  end
end
