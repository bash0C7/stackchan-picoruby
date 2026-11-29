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

  class StubCamera
    attr_accessor :faces, :text, :state, :seq
    attr_reader :calls

    def initialize
      @faces = []
      @text  = ""
      @state = "running"
      @seq   = 0
      @calls = []
    end

    def start
      @calls << :start
    end

    def stop
      @calls << :stop
    end

    def snapshot
      { state: @state, faces: @faces, text: @text, seq: @seq }
    end
  end

  FACES  = [:smile, :joy, :sad]
  LIGHTS = [[:red, :blue, :solid], [:green, :yellow, :blink]]
  POSES  = [{ yaw_left: 40, pitch_up: 10 }, { yaw_right: 20 }, { pitch_up: 25 }]
  PROMPTS = ["ひとつめ", "ふたつめ"]
  GREET = ["auto chat=（カメラに人の顔が映った）目の前に来た人に、あなたから先に話しかけて", "speak=いいね"]
  SEEN  = "auto expression=neutral open:0 smile:0 brow:0 turn:0"

  class StubMind
    attr_reader :asked
    attr_accessor :reply, :last_choice

    def initialize
      @asked = []
      @reply = nil
      @last_choice = nil
    end

    def correct(text)
      @asked << text
      @reply
    end
  end

  def read_prompt(text)
    "auto chat=（カメラに文字が映った）見せてくれた文字は「#{text}」。この内容について、あなたの感想をひとこと話して"
  end

  def build(ai_every: nil, prompts: [], camera: nil, mind: nil, react_ms: 20_000)
    FakeClock.reset(0)
    voice = StubVoice.new
    @clock = DemoClock.new
    clock = @clock
    @voice = voice
    @demo = StackChan::Controller::AutoDemo.new(faces: FACES, lights: LIGHTS, poses: POSES, prompts: prompts,
                                                ai_every: ai_every, camera: camera, mind: mind, react_ms: react_ms,
                                                clock: -> { clock.now })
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

  def build_with_camera
    @camera = StubCamera.new
    @mind = StubMind.new
    build(camera: @camera, mind: @mind)
    out(:auto_start)
  end

  def face(x, width = 0.2)
    { x: x, y: 0.4, width: width, height: width }
  end

  def order(line)
    line.split(" robot=")[0]
  end

  def test_following_the_face_shows_what_the_robot_answered
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    line = out(:auto_step)[2]
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(line)
    assert_equal true, line.include?(" robot=<YL_actual:")
  end

  def test_watching_shows_the_camera_state_and_how_many_frames_it_analysed
    build_with_camera
    @camera.state = "stopped"
    @camera.seq = 42
    assert_equal ["auto watching state=stopped seq=42"], out(:auto_step)
  end

  def test_start_and_stop_drive_the_camera
    build_with_camera
    out(:auto_stop)
    assert_equal [:start, :stop], @camera.calls
  end

  def test_an_arriving_face_is_greeted_without_moving_the_head
    build_with_camera
    @camera.faces = [face(0.6)]
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal [SEEN] + GREET, result
    assert_equal [], frames.select { |f| f.start_with?("<Y") || f.start_with?("<PU") }
  end

  def test_the_biggest_face_is_the_one_the_head_follows
    build_with_camera
    @camera.faces = [face(0.0, 0.1).merge({ turn: 0.4 }), face(0.7, 0.3).merge({ turn: -0.2 })]
    out(:auto_step)
    @clock.now = 60_000
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(out(:auto_step)[2])
  end

  def test_a_face_that_stays_is_greeted_once
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @clock.now = 60_000
    result = out(:auto_step)
    assert_equal [SEEN, "auto led=red/blue/solid face=neutral"], result[0, 2]
    assert_equal "auto servo=yaw_left=0 pitch_up=10", order(result[2])
    assert_equal ["#{StackChan::Controller::AutoDemo::GREET_PROMPT}\n（目の前の人の表情: neutral）"], @voice.asked
  end

  def test_a_returning_face_is_greeted_again_only_after_react_ms
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @camera.faces = []
    out(:auto_step)
    @camera.faces = [face(0.4)]
    @clock.now = 19_999
    assert_equal "auto led=red/blue/solid face=neutral", out(:auto_step)[1]
    @camera.faces = []
    out(:auto_step)
    @camera.faces = [face(0.4)]
    @clock.now = 20_000
    assert_equal GREET, out(:auto_step)[-2..-1]
  end

  def test_new_text_is_read_and_talked_about_once
    build_with_camera
    @camera.text = "Ruby"
    assert_equal ["auto read=Ruby", "auto fixed=Ruby", read_prompt("Ruby"), "speak=いいね"], out(:auto_step)
    @clock.now = 60_000
    assert_equal ["auto watching state=running seq=0"], out(:auto_step)
  end

  def test_reading_text_does_not_move_the_head
    build_with_camera
    @mind.last_choice = { "say" => "いいね", "face" => "smile" }
    @camera.text = "Ruby"
    @camera.faces = [face(0.4).merge({ turn: -0.3 })]
    frames = frames_of { out(:auto_step) }
    assert_equal [], frames.select { |f| f.start_with?("<Y") || f.start_with?("<PU") }
  end

  def test_text_wins_over_an_arriving_face
    build_with_camera
    @camera.text = "Ruby"
    @camera.faces = [face(0.4)]
    assert_equal "auto read=Ruby", out(:auto_step)[1]
  end

  def test_lines_of_text_are_joined_into_one
    build_with_camera
    @camera.text = "11:45まで\n昼食"
    assert_equal "auto read=11:45まで / 昼食", out(:auto_step)[0]
    assert_equal ["11:45まで / 昼食"], @mind.asked
  end

  def test_long_text_is_cut_to_the_limit
    build_with_camera
    @camera.text = "あ" * 100
    out(:auto_step)
    assert_equal ["あ" * 80], @mind.asked
  end

  def test_the_corrected_text_is_shown_on_the_robot_and_becomes_the_question
    build_with_camera
    @mind.reply = "リハーサル後"
    @camera.text = "7ハーサル後"
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal ["auto read=7ハーサル後", "auto fixed=リハーサル後", read_prompt("リハーサル後"), "speak=いいね"], result
    assert_equal 1, frames.select { |f| f.include?("text:リハーサル後") }.size
  end

  def expression(features)
    StackChan::Controller::AutoDemo.expression(features)
  end

  def test_the_expression_comes_from_the_mouth_and_the_brows
    assert_equal :joy, expression({ mouth_open: 0.3, smile: 0.05, brow: 0.1 })
    assert_equal :surprised, expression({ mouth_open: 0.3, smile: 0.0, brow: 0.1 })
    assert_equal :smile, expression({ mouth_open: 0.1, smile: 0.05, brow: 0.1 })
    assert_equal :sad, expression({ mouth_open: 0.1, smile: -0.05, brow: 0.1 })
    assert_equal :angry, expression({ mouth_open: 0.1, smile: 0.0, brow: 0.05 })
    assert_equal :neutral, expression({ mouth_open: 0.1, smile: 0.0, brow: 0.1 })
  end

  def test_a_face_without_features_reads_as_neutral
    assert_equal :neutral, expression({ x: 0.4, y: 0.4, width: 0.2, height: 0.2 })
  end

  def test_a_watched_face_sets_the_robots_expression_instead_of_the_cycle
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @camera.faces = [face(0.4).merge({ mouth_open: 0.1, smile: 0.06, brow: 0.1 })]
    @clock.now = 60_000
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal ["auto expression=smile open:10 smile:6 brow:10 turn:0", "auto led=red/blue/solid face=smile"], result[0, 2]
    assert_equal ["<F:1>\n"], frames.select { |f| f.start_with?("<F:") }
  end

  def test_without_a_face_in_view_the_camera_mode_only_watches
    build_with_camera
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal ["auto watching state=running seq=0"], result
    assert_equal [], frames
  end

  def test_tracking_needs_no_rest_and_skips_an_unchanged_pose
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    out(:auto_step)
    @clock.now = 60_700
    @camera.faces = [face(0.4).merge({ turn: 0.2 })]
    assert_equal "auto servo=yaw_right=20 pitch_up=10", order(out(:auto_step)[2])
    @clock.now = 61_400
    assert_equal 2, out(:auto_step).size
  end

  def test_a_chat_step_with_a_face_in_view_shows_the_expression_first
    @camera = StubCamera.new
    build(ai_every: 2, prompts: PROMPTS, camera: @camera)
    out(:auto_start)
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @camera.faces = [face(0.4).merge({ mouth_open: 0.3, smile: 0.05, brow: 0.1 })]
    @clock.now = 60_000
    assert_equal ["auto expression=joy open:30 smile:5 brow:10 turn:0", "auto chat=ひとつめ", "speak=いいね"], out(:auto_step)
  end

  def test_the_face_the_model_chose_is_shown_and_the_head_stays
    build_with_camera
    @mind.last_choice = { "say" => "いいね", "face" => "joy" }
    @camera.faces = [face(0.6)]
    result = nil
    frames = frames_of { result = out(:auto_step) }
    assert_equal [SEEN, GREET[0], "auto ai face=joy", GREET[1]], result
    assert_equal ["<F:2>\n"], frames.select { |f| f.start_with?("<F:") }
    assert_equal [], frames.select { |f| f.start_with?("<Y") || f.start_with?("<PU") }
  end

  def test_the_head_follows_the_way_the_face_is_turned
    build_with_camera
    @camera.faces = [face(0.4)]
    out(:auto_step)
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(out(:auto_step)[2])
    @clock.now = 120_000
    @camera.faces = [face(0.4).merge({ turn: 0.6 })]
    assert_equal "auto servo=yaw_right=40 pitch_up=10", order(out(:auto_step)[2])
  end

  def test_a_failed_or_empty_correction_keeps_the_text_as_read
    build_with_camera
    @mind.reply = ""
    @camera.text = "7ハーサル後"
    assert_equal "auto fixed=7ハーサル後", out(:auto_step)[1]
  end
end
