class AutoDemoTest < Picotest::Test
  class StubVoice
    attr_reader :asked
    attr_accessor :reply

    def initialize
      @asked = []
      @reply = "いいね"
      @gate = nil
    end

    def hold
      @gate = Task::Queue.new
    end

    def release
      @gate.push(true)
      @gate = nil
    end

    def respond(text, _state)
      @asked << text
      gate = @gate
      gate.pop if gate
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
  GREET = "auto chat=（カメラに人の顔が映った）目の前に来た人に、あなたから先に話しかけて"
  SEEN  = "auto expression=neutral open:0 smile:0 brow:0 turn:0"
  WATCHING = "auto watching state=running seq=0"
  PASSES = 200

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

  def settle
    i = 0
    while i < PASSES
      Task.pass
      i += 1
    end
  end

  def out(name)
    settle
    result = @controller.act(name, "")
    assert_equal :ok, result[:status]
    result[:out]
  end

  def step
    out(:auto_step)
  end

  def frames_of
    before = @radio.rx_frames.size
    yield
    @radio.rx_frames[before..-1]
  end

  def head_frames(frames)
    frames.select { |f| f.start_with?("<Y") || f.start_with?("<PU") }
  end

  def servo_line(lines)
    lines.find { |l| l.start_with?("auto servo=") }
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
    frames = frames_of { result = step }
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], result
    assert_equal ["<L:1,R:255,G:0,B:0,S:R,M:s>\n", "<L:1,R:0,G:0,B:255,S:L,M:s>\n", "<F:1>\n", "<YL:40,PU:10,T:600>\n"], frames
  end

  def test_the_head_moves_only_after_the_move_and_the_rest_have_passed
    out(:auto_start)
    step
    @clock.now = 3_599
    assert_equal ["auto led=green/yellow/blink face=joy"], step
    @clock.now = 3_600
    assert_equal ["auto led=red/blue/solid face=sad", "auto servo=yaw_right=20"], step
  end

  def test_faces_lights_and_poses_cycle_on_their_own_indexes
    out(:auto_start)
    lines = []
    6.times do
      lines.concat(step)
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
    step
    out(:auto_start)
    @clock.now = 0
    assert_equal 2, step.size
  end

  def test_start_resets_the_cycles
    out(:auto_start)
    step
    out(:auto_start)
    @clock.now = 0
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], step
  end

  def test_without_ai_every_no_step_chats
    out(:auto_start)
    10.times { step }
    assert_equal [], @voice.asked
  end

  def test_a_chat_step_asks_and_keeps_the_demo_moving
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    step
    @clock.now = 4_000
    result = nil
    frames = frames_of { result = step }
    assert_equal ["auto chat=ひとつめ", "auto led=green/yellow/blink face=joy", "auto servo=yaw_right=20"], result
    assert_equal ["<YR:20,T:600>\n"], head_frames(frames)
  end

  def test_the_reply_comes_on_a_later_step_and_the_next_chat_waits_ai_every_steps_from_it
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    results = []
    6.times do
      @clock.now += 4_000
      results << step
    end
    assert_equal "auto chat=ひとつめ", results[1][0]
    assert_equal "speak=いいね", results[2][0]
    assert_equal false, results[3].any? { |l| l.start_with?("auto chat=") || l.start_with?("speak=") }
    assert_equal "auto chat=ふたつめ", results[4][0]
    assert_equal "speak=いいね", results[5][0]
    assert_equal ["ひとつめ", "ふたつめ"], @voice.asked
    assert_equal ["いいね", "いいね"], @replies
  end

  def test_while_the_model_thinks_each_step_says_so_and_keeps_moving
    build(ai_every: 1, prompts: PROMPTS)
    @voice.hold
    out(:auto_start)
    step
    @clock.now = 4_000
    result = step
    assert_equal ["auto thinking", "auto led=green/yellow/blink face=joy", "auto servo=yaw_right=20"], result
    @voice.release
    assert_equal "speak=いいね", step[0]
  end

  def test_a_touch_since_the_last_chat_becomes_the_next_prompt_once
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    step
    step
    step
    @voice.asked.clear
    @demo.touched(:back)
    step
    assert_equal "auto chat=頭をなでられたよ", step[0]
    step
    step
    assert_equal "auto chat=ふたつめ", step[0]
  end

  def test_no_speak_line_when_there_is_no_reply
    build(ai_every: 1, prompts: PROMPTS)
    @voice.reply = nil
    out(:auto_start)
    step
    assert_equal false, step.any? { |l| l.start_with?("speak=") }
  end

  def test_start_clears_a_recorded_touch
    build(ai_every: 1, prompts: PROMPTS)
    @demo.touched(:back)
    out(:auto_start)
    assert_equal "auto chat=ひとつめ", step[0]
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
    step
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    line = servo_line(step)
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(line)
    assert_equal true, line.include?(" robot=<YL_actual:")
  end

  def test_watching_shows_the_camera_state_and_how_many_frames_it_analysed
    build_with_camera
    @camera.state = "stopped"
    @camera.seq = 42
    assert_equal ["auto watching state=stopped seq=42"], step
  end

  def test_start_and_stop_drive_the_camera
    build_with_camera
    out(:auto_stop)
    assert_equal [:start, :stop], @camera.calls
  end

  def test_an_arriving_face_is_greeted_and_the_head_only_follows_the_face
    build_with_camera
    @camera.faces = [face(0.6)]
    result = nil
    frames = frames_of { result = step }
    assert_equal [SEEN, GREET, "auto led=red/blue/solid face=neutral"], result[0, 3]
    assert_equal "auto servo=yaw_left=0 pitch_up=10", order(result[3])
    assert_equal ["<YL:0,PU:10,T:600>\n"], head_frames(frames)
    assert_equal "speak=いいね", step[1]
  end

  def test_the_head_keeps_following_the_face_while_the_robot_thinks
    build_with_camera
    @voice.hold
    @camera.faces = [face(0.4)]
    step
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    result = step
    assert_equal "auto thinking", result[1]
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(servo_line(result))
    @voice.release
    assert_equal "speak=いいね", step[1]
  end

  def test_the_biggest_face_is_the_one_the_head_follows
    build_with_camera
    @camera.faces = [face(0.0, 0.1).merge({ turn: 0.4 }), face(0.7, 0.3).merge({ turn: -0.2 })]
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(servo_line(step))
  end

  def test_a_face_that_stays_is_greeted_once
    build_with_camera
    @camera.faces = [face(0.4)]
    step
    @clock.now = 60_000
    assert_equal [SEEN, "speak=いいね", "auto led=green/yellow/blink face=neutral"], step
    @clock.now = 120_000
    assert_equal [SEEN, "auto led=red/blue/solid face=neutral"], step
    assert_equal ["#{StackChan::Controller::AutoDemo::GREET_PROMPT}\n（目の前の人の表情: neutral）"], @voice.asked
  end

  def test_a_returning_face_is_greeted_again_only_after_react_ms
    build_with_camera
    @camera.faces = [face(0.4)]
    step
    @camera.faces = []
    step
    @camera.faces = [face(0.4)]
    @clock.now = 19_999
    assert_equal false, step.include?(GREET)
    @camera.faces = []
    step
    @camera.faces = [face(0.4)]
    @clock.now = 20_000
    assert_equal GREET, step[1]
  end

  def test_a_reply_that_comes_after_the_face_left_is_still_spoken
    build_with_camera
    @camera.faces = [face(0.4)]
    step
    @camera.faces = []
    assert_equal [WATCHING, "speak=いいね"], step
  end

  def live_data
    GC.start
    ObjectSpace.count_objects[:T_DATA]
  end

  def test_chats_leave_no_task_behind_once_they_are_answered
    build(ai_every: 2, prompts: PROMPTS)
    out(:auto_start)
    before = live_data
    20.times do
      @clock.now += 4_000
      step
    end
    assert_true @voice.asked.size >= 5
    assert_true live_data - before <= 1
  end

  def test_reading_text_leaves_no_task_behind_once_it_is_talked_about
    build_with_camera
    @camera.text = "Ruby"
    before = live_data
    step
    step
    assert_equal [WATCHING, "speak=いいね"], step
    assert_equal 0, live_data - before
  end

  def test_new_text_is_read_and_talked_about_once
    build_with_camera
    @camera.text = "Ruby"
    assert_equal [WATCHING, "auto read=Ruby"], step
    assert_equal [WATCHING, "auto fixed=Ruby", read_prompt("Ruby")], step
    assert_equal [WATCHING, "speak=いいね"], step
    @clock.now = 60_000
    assert_equal [WATCHING], step
  end

  def test_reading_text_moves_the_head_only_to_follow_the_face
    build_with_camera
    @mind.last_choice = { "say" => "いいね", "face" => "smile" }
    @camera.text = "Ruby"
    @camera.faces = [face(0.4).merge({ turn: -0.3 })]
    frames = frames_of { 3.times { step } }
    assert_equal ["<YL:30,PU:10,T:600>\n"], head_frames(frames)
  end

  def test_text_wins_over_an_arriving_face
    build_with_camera
    @camera.text = "Ruby"
    @camera.faces = [face(0.4)]
    assert_equal "auto read=Ruby", step[1]
  end

  def test_lines_of_text_are_joined_into_one
    build_with_camera
    @camera.text = "11:45まで\n昼食"
    assert_equal "auto read=11:45まで / 昼食", step[1]
    settle
    assert_equal ["11:45まで / 昼食"], @mind.asked
  end

  def test_long_text_is_cut_to_the_limit
    build_with_camera
    @camera.text = "あ" * 100
    step
    settle
    assert_equal ["あ" * 80], @mind.asked
  end

  def test_the_corrected_text_is_shown_on_the_robot_and_becomes_the_question
    build_with_camera
    @mind.reply = "リハーサル後"
    @camera.text = "7ハーサル後"
    assert_equal [WATCHING, "auto read=7ハーサル後"], step
    result = nil
    frames = frames_of { result = step }
    assert_equal [WATCHING, "auto fixed=リハーサル後", read_prompt("リハーサル後")], result
    assert_equal 1, frames.select { |f| f.include?("text:リハーサル後") }.size
  end

  def test_a_failed_or_empty_correction_keeps_the_text_as_read
    build_with_camera
    @mind.reply = ""
    @camera.text = "7ハーサル後"
    step
    assert_equal "auto fixed=7ハーサル後", step[1]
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
    step
    step
    @camera.faces = [face(0.4).merge({ mouth_open: 0.1, smile: 0.06, brow: 0.1 })]
    @clock.now = 60_000
    result = nil
    frames = frames_of { result = step }
    assert_equal ["auto expression=smile open:10 smile:6 brow:10 turn:0", "auto led=red/blue/solid face=smile"], result[0, 2]
    assert_equal ["<F:1>\n"], frames.select { |f| f.start_with?("<F:") }
  end

  def test_without_a_face_in_view_the_camera_mode_only_watches
    build_with_camera
    result = nil
    frames = frames_of { result = step }
    assert_equal [WATCHING], result
    assert_equal [], frames
  end

  def test_tracking_needs_no_rest_and_skips_an_unchanged_pose
    build_with_camera
    @camera.faces = [face(0.4)]
    step
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    step
    @clock.now = 60_700
    @camera.faces = [face(0.4).merge({ turn: 0.2 })]
    assert_equal "auto servo=yaw_right=20 pitch_up=10", order(servo_line(step))
    @clock.now = 61_400
    assert_nil servo_line(step)
  end

  def test_a_chat_step_with_a_face_in_view_carries_the_expression
    @camera = StubCamera.new
    build(ai_every: 2, prompts: PROMPTS, camera: @camera)
    out(:auto_start)
    @camera.faces = [face(0.4)]
    step
    step
    step
    @camera.faces = [face(0.4).merge({ mouth_open: 0.3, smile: 0.05, brow: 0.1 })]
    @clock.now = 60_000
    assert_equal ["auto expression=joy open:30 smile:5 brow:10 turn:0", "auto chat=ひとつめ"], step[0, 2]
    settle
    assert_equal "ひとつめ\n（目の前の人の表情: joy）", @voice.asked[-1]
  end

  def test_the_face_the_model_chose_is_shown_on_the_reply_step_and_the_head_stays
    build_with_camera
    @mind.last_choice = { "say" => "いいね", "face" => "joy" }
    @camera.faces = [face(0.6)]
    step
    result = nil
    frames = frames_of { result = step }
    assert_equal [SEEN, "auto ai face=joy", "speak=いいね"], result
    assert_equal ["<F:2>\n"], frames.select { |f| f.start_with?("<F:") }
    assert_equal [], head_frames(frames)
  end

  def test_the_head_follows_the_way_the_face_is_turned
    build_with_camera
    @camera.faces = [face(0.4)]
    step
    @clock.now = 60_000
    @camera.faces = [face(0.4).merge({ turn: -0.2 })]
    assert_equal "auto servo=yaw_left=20 pitch_up=10", order(servo_line(step))
    @clock.now = 120_000
    @camera.faces = [face(0.4).merge({ turn: 0.6 })]
    assert_equal "auto servo=yaw_right=40 pitch_up=10", order(servo_line(step))
  end
end
