class AutoDemoTest < Picotest::Test
  class StubVoice
    attr_reader :asked
    attr_accessor :reply

    def initialize
      @asked = []
      @reply = "いいね"
    end

    def respond(text, _state)
      @asked << text
      @reply
    end
  end

  class DemoClock
    attr_accessor :now

    def initialize
      @now = 0
    end
  end

  FACES  = [:smile, :joy, :sad]
  LIGHTS = [[:red, :blue, :solid], [:green, :yellow, :blink]]
  POSES  = [{ yaw_left: 40, pitch_up: 10 }, { yaw_right: 20 }, { pitch_up: 25 }]
  PROMPTS = ["ひとつめ", "ふたつめ"]

  def build(ai_every: nil, prompts: [])
    FakeClock.reset(0)
    voice = StubVoice.new
    @clock = DemoClock.new
    clock = @clock
    @voice = voice
    @demo = StackChan::Controller::AutoDemo.new(faces: FACES, lights: LIGHTS, poses: POSES, prompts: prompts,
                                                ai_every: ai_every, clock: -> { clock.now })
    demo = @demo
    @replies = []
    replies = @replies
    controller = StackChan.controller do |c|
      c.voice voice
      c.action(:auto_start) { |s, _a| demo.start(s) }
      c.action(:auto_step) { |s, _a| demo.step(s) }
      c.action(:auto_stop) { |s, _a| demo.stop(s) }
      c.on_reply { |_s, text| replies << text }
    end
    @radio = FakeRobotRadio.new
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: @radio, log_fn: ->(_line) {})
    controller.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {}, out: ->(_line) {})
    @controller = controller
  end

  def setup
    build
  end

  def out(name)
    result = @controller.act(name, "")
    assert_equal :ok, result[:status]
    result[:out]
  end

  def frames_of
    before = @radio.rx_frames.size
    yield
    @radio.rx_frames[before..-1]
  end

  def test_start_turns_the_torque_on_and_shows_neutral
    result = nil
    frames = frames_of { result = out(:auto_start) }
    assert_equal "auto start", result
    assert_equal ["<torque:on>\n", "<F:0>\n"], frames
  end

  def test_a_step_sets_both_leds_then_the_face_then_moves_the_head
    out(:auto_start)
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], result
    assert_equal ["<L:1,R:255,G:0,B:0,S:R,M:s>\n", "<L:1,R:0,G:0,B:255,S:L,M:s>\n", "<F:1>\n", "<YL:40,PU:10,T:600>\n"], frames
  end

  def test_the_head_moves_only_after_the_move_and_the_rest_have_passed
    out(:auto_start)
    out(:auto_step)
    @clock.now = 3_599
    assert_equal ["auto led=green/yellow/blink face=joy"], out(:auto_step)
    @clock.now = 3_600
    assert_equal ["auto led=red/blue/solid face=sad", "auto servo=yaw_right=20"], out(:auto_step)
  end

  def test_faces_lights_and_poses_cycle_on_their_own_indexes
    out(:auto_start)
    lines = []
    6.times do
      lines.concat(out(:auto_step))
      @clock.now += 4_000
    end
    faces = lines.select { |l| l.start_with?("auto led") }.map { |l| l.split("face=")[1] }
    assert_equal ["smile", "joy", "sad", "smile", "joy", "sad"], faces
    leds = lines.select { |l| l.start_with?("auto led") }.map { |l| l.split(" ")[1] }
    assert_equal ["led=red/blue/solid", "led=green/yellow/blink", "led=red/blue/solid", "led=green/yellow/blink",
                  "led=red/blue/solid", "led=green/yellow/blink"], leds
    servos = lines.select { |l| l.start_with?("auto servo") }
    assert_equal ["auto servo=yaw_left=40 pitch_up=10", "auto servo=yaw_right=20", "auto servo=pitch_up=25",
                  "auto servo=yaw_left=40 pitch_up=10", "auto servo=yaw_right=20", "auto servo=pitch_up=25"], servos
  end

  def test_the_head_is_free_right_after_start
    out(:auto_step)
    out(:auto_start)
    @clock.now = 0
    assert_equal 2, out(:auto_step).size
  end

  def test_start_resets_the_cycles
    out(:auto_start)
    out(:auto_step)
    out(:auto_start)
    @clock.now = 0
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], out(:auto_step)
  end

  def test_without_ai_every_no_step_chats
    out(:auto_start)
    10.times { out(:auto_step) }
    assert_equal [], @voice.asked
  end

  def test_every_nth_step_chats_with_the_prompts_in_turn_and_speaks_the_reply
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    results = []
    frames = frames_of do
      4.times do
        @clock.now += 4_000
        results << out(:auto_step)
      end
    end
    assert_equal ["auto chat=ひとつめ", "speak=いいね"], results[1]
    assert_equal ["auto chat=ふたつめ", "speak=いいね"], results[3]
    assert_equal ["ひとつめ", "ふたつめ"], @voice.asked
    assert_equal 2, results[0].size
    assert_equal ["いいね", "いいね"], @replies
    assert_equal 2, frames.select { |f| f.start_with?("<YL:") || f.start_with?("<YR:") || f.start_with?("<PU:") }.size
  end

  def test_a_touch_since_the_last_chat_becomes_the_next_prompt_once
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    out(:auto_step)
    @controller.act(:auto_step, "")
    @voice.asked.clear
    @demo.touched(:back)
    out(:auto_step)
    assert_equal ["auto chat=頭をなでられたよ", "speak=いいね"], out(:auto_step)
    out(:auto_step)
    assert_equal ["auto chat=ふたつめ", "speak=いいね"], out(:auto_step)
  end

  def test_a_chat_step_does_nothing_else
    build(ai_every: 1, prompts: PROMPTS)
    out(:auto_start)
    frames = frames_of { out(:auto_step) }
    assert_equal [], frames
  end

  def test_no_speak_line_when_there_is_no_reply
    build(ai_every: 1, prompts: PROMPTS)
    @voice.reply = nil
    out(:auto_start)
    assert_equal ["auto chat=ひとつめ"], out(:auto_step)
  end

  def test_start_clears_a_recorded_touch
    build(ai_every: 1, prompts: PROMPTS)
    @demo.touched(:back)
    out(:auto_start)
    assert_equal ["auto chat=ひとつめ", "speak=いいね"], out(:auto_step)
  end

  def test_stop_shows_neutral_and_turns_the_leds_off
    result = nil
    frames = frames_of { result = out(:auto_stop) }
    assert_equal "auto stop", result
    assert_equal ["<F:0>\n", "<L:1,R:0,G:0,B:0,S:B,M:o>\n"], frames
  end
end
