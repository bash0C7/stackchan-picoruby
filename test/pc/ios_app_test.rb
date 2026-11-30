class IosAppTest < Picotest::Test
  PATH = "/tmp/_ios_app_test_app.rb"
  DETAIL = "<YR_actual:0,PU_actual:0>"

  class Capture
    attr_reader :out

    def initialize
      @out = ""
    end

    def write(s)
      @out += s
      s.bytesize
    end
  end

  def setup
    FakeClock.reset(0)
    FoundationModel::Session.reset
    Vision::Camera.reset
    src = File.open("#{ENV['STACKCHAN_REPO_ROOT']}/apps/ios/app.rb", "r") { |f| f.read }
    File.open(PATH, "w") { |f| f.write(src.sub("App = ", "IosApp = ")) }
    load PATH
    @radio = FakeRobotRadio.new
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: @radio, log_fn: ->(_line) {})
    @lines = []
    lines = @lines
    @daemon = IosApp.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {},
                          out: ->(line) { lines << line })
  end

  def ok(out)
    { status: :ok, out: out, message: nil }
  end

  def test_each_face_button_shows_its_face
    assert_equal ok("OK face=neutral"), @daemon.act("neutral", "")
    assert_equal ok("OK face=smile"), @daemon.act("smile", "")
    assert_equal ok("OK face=joy"), @daemon.act("joy", "")
    assert_equal ok("OK face=surprised"), @daemon.act("surprised", "")
    assert_equal ok("OK face=sad"), @daemon.act("sad", "")
    assert_equal ok("OK face=angry"), @daemon.act("angry", "")
    assert_equal ["<F:0>\n", "<F:1>\n", "<F:2>\n", "<F:3>\n", "<F:4>\n", "<F:5>\n"], @radio.rx_frames
  end

  def test_each_led_button_sends_its_colour_solid_on_both_sides
    frames = { "red" => "R:255,G:0,B:0", "green" => "R:0,G:255,B:0", "blue" => "R:0,G:0,B:255",
               "yellow" => "R:255,G:255,B:0", "cyan" => "R:0,G:255,B:255", "magenta" => "R:255,G:0,B:255",
               "white" => "R:255,G:255,B:255" }
    frames.each do |color, rgb|
      assert_equal ok("OK led=both/#{color}/solid"), @daemon.act("led_#{color}", "")
    end
    assert_equal frames.values.map { |rgb| "<L:1,#{rgb},S:B,M:s>\n" }, @radio.rx_frames
  end

  def test_led_off_button_turns_both_sides_off
    assert_equal ok("OK led=both/off/off"), @daemon.act("led_off", "")
    assert_equal ["<L:1,R:0,G:0,B:0,S:B,M:o>\n"], @radio.rx_frames
  end

  def test_no_button_answers_an_error_to_the_default_speech_sentence
    sentence = "ぼくスタックチャン、かわいいよ"
    IosApp.__send__(:actions, "")
    names = @lines.map { |l| l.split("\t")[0] } - %w[connect status]
    @lines.clear
    failing = names.select do |name|
      reply = @daemon.act(name, sentence)
      reply[:status] != :ok || reply[:out].to_s.start_with?("error")
    end
    assert_equal [], failing
  end

  def tick_for(ms)
    t = FakeClock.now + ms
    while FakeClock.now < t
      sleep_ms 250
      @daemon.tick
    end
  end

  def settle
    i = 0
    while i < 200
      Task.pass
      i += 1
    end
  end

  def auto_steps(n, name = "auto_step")
    results = []
    n.times do
      settle
      FakeClock.sleep(4_000)
      results << @daemon.act(name, "")[:out]
    end
    settle
    results
  end

  def test_chat_answers_the_reply_as_a_speak_line_and_leaves_the_subtitle_to_the_speech
    FoundationModel::Session.choice = { "say" => "やっほー", "face" => "smile" }
    assert_equal ok("speak=やっほー"), @daemon.act("chat", "元気？")
    assert_equal ["<F:1>\n"], @radio.rx_frames
    assert_equal [], @radio.speaker.played
    assert_equal [["元気？", 10_000]], FoundationModel::Session.prompts
    mind = StackChan::Controller::Mind
    assert_equal [mind::PERSONA + mind::BODY_NOTE], FoundationModel::Session.instructions
  end

  def test_chat_without_a_reply_answers_reply_none
    FoundationModel::Session.error = FoundationModel::GenerationError.new("guardrail")
    saved = $stderr
    $stderr = Capture.new
    begin
      assert_equal ok("reply=(none)"), @daemon.act("chat", "元気？")
    ensure
      $stderr = saved
    end
    assert_equal [], @radio.rx_frames
  end

  def test_auto_start_turns_the_torque_on_and_shows_neutral
    assert_equal ok("auto start"), @daemon.act("auto_start", "")
    assert_equal ["<torque:on>\n", "<F:0>\n"], @radio.rx_frames
  end

  def test_the_first_auto_step_lights_shows_a_face_and_moves_the_head
    @daemon.act("auto_start", "")
    @radio.rx_frames.clear
    assert_equal ok(["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"]), @daemon.act("auto_step", "")
    assert_equal ["<L:1,R:255,G:0,B:0,S:R,M:s>\n", "<L:1,R:0,G:0,B:255,S:L,M:s>\n", "<F:1>\n", "<YL:40,PU:10,T:600>\n"],
                 @radio.rx_frames
  end

  def test_an_auto_step_from_the_bridge_prints_one_line_per_output_line
    IosApp.__send__(:auto_start, "")
    @lines.clear
    IosApp.__send__(:auto_step, "")
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], @lines
  end

  def test_the_fifth_auto_step_asks_the_model_and_a_later_step_answers_a_speak_line
    @daemon.act("auto_start", "")
    FoundationModel::Session.choice = { "say" => "こんにちは！", "face" => "joy" }
    results = auto_steps(6)
    assert_equal "auto chat=来てくれた人にあいさつして", results[4][0]
    assert_equal ["auto ai face=joy", "speak=こんにちは！"], results[5][0, 2]
    assert_equal [["今の状況:\n- 今の表情: sad\n\n問いかけ: 来てくれた人にあいさつして", 10_000]], FoundationModel::Session.prompts
    shown = @radio.rx_frames.rindex("<F:1>\n")
    assert_equal "<F:2>\n", @radio.rx_frames[shown + 1]
    assert_equal false, @radio.rx_frames.any? { |f| f.include?("こんにちは") }
    assert_equal [], @radio.speaker.played
  end

  def test_a_head_touch_becomes_the_next_prompt
    @daemon.act("auto_start", "")
    @radio.touch(1)
    tick_for(2_000)
    auto_steps(5)
    assert_equal [["今の状況:\n- 今の表情: sad\n\n問いかけ: 頭をなでられたよ", 10_000]], FoundationModel::Session.prompts
  end

  def test_an_auto_step_without_a_reply_prints_no_speak_line
    @daemon.act("auto_start", "")
    FoundationModel::Session.error = FoundationModel::GenerationError.new("guardrail")
    saved = $stderr
    $stderr = Capture.new
    begin
      results = auto_steps(6)
    ensure
      $stderr = saved
    end
    assert_equal "auto chat=来てくれた人にあいさつして", results[4][0]
    assert_equal false, results[5].any? { |l| l.start_with?("speak=") || l.start_with?("auto ai face=") }
  end

  def test_react_start_and_stop_drive_the_front_camera
    @daemon.act("react_start", "")
    @daemon.act("react_stop", "")
    assert_equal [:start, :stop], Vision::Camera.calls
  end

  def test_a_face_in_front_of_the_camera_gets_a_greeting_from_the_model
    FoundationModel::Session.choice = { "say" => "いらっしゃい！", "face" => "smile" }
    @daemon.act("react_start", "")
    Vision::Camera.faces = [{ x: 0.4, y: 0.4, width: 0.2, height: 0.2 }]
    asked, answered = auto_steps(2, "react_step")
    seen = "auto expression=neutral open:0 smile:0 brow:0 turn:0"
    assert_equal [seen, "auto chat=#{StackChan::Controller::AutoDemo::GREET_PROMPT}"], asked[0, 2]
    assert_equal [seen, "auto ai face=smile", "speak=いらっしゃい！"], answered
  end

  def test_text_shown_to_the_camera_is_corrected_by_the_model_then_becomes_the_prompt
    FoundationModel::Session.reply = "RubyKaigi"
    @daemon.act("react_start", "")
    Vision::Camera.text = "RubvKaigi"
    auto_steps(2, "react_step")
    assert_equal ["RubvKaigi", 4_000], FoundationModel::Session.prompts[0]
    assert_equal StackChan::Controller::Mind::CORRECT_INSTRUCTIONS, FoundationModel::Session.instructions[0]
    question = FoundationModel::Session.prompts[1][0].split("問いかけ: ")[-1]
    assert_equal "（カメラに文字が映った）見せてくれた文字は「RubyKaigi」。この内容について、あなたの感想をひとこと話して", question
  end

  def test_auto_stop_shows_neutral_and_turns_the_leds_off
    assert_equal ok("auto stop"), @daemon.act("auto_stop", "")
    assert_equal ["<F:0>\n", "<L:1,R:0,G:0,B:0,S:B,M:o>\n"], @radio.rx_frames
  end

  def test_head_buttons
    assert_equal ok("OK head=left <YL_actual:40,PU_actual:0>"), @daemon.act("left", "")
    assert_equal ok("OK head=center <YR_actual:0,PU_actual:0>"), @daemon.act("center", "")
    assert_equal ok("OK head=right <YR_actual:40,PU_actual:0>"), @daemon.act("right", "")
    assert_equal ok("OK head=up <YR_actual:40,PU_actual:29>"), @daemon.act("up", "")
    assert_equal ["<YL:40,T:400>\n", "<YL:0,PU:0,T:400>\n", "<YR:40,T:400>\n", "<PU:30,T:400>\n"], @radio.rx_frames
  end

  def test_subtitle_sends_the_whole_text
    assert_equal ok("OK subtitle=やあ ねえ"), @daemon.act("subtitle", "やあ ねえ")
    assert_equal ["<text:やあ ねえ>\n"], @radio.rx_frames
  end

  def test_selftest
    assert_equal ok("OK selftest detail=\"#{DETAIL}\\n\""), @daemon.act("selftest", "")
    assert_equal ["<selftest:run>\n"], @radio.rx_frames
  end

  def test_amp_volume_buttons_step_the_robot_amp_by_3_db
    assert_equal ok("OK amp_volume=-3"), @daemon.act("amp_volume_down", "")
    assert_equal(-3, @radio.speaker.volume_db)
    assert_equal ok("OK amp_volume=0"), @daemon.act("amp_volume_up", "")
  end

  def test_the_app_holds_the_link_for_ten_seconds
    assert_equal 10_000, IosApp.hold_ms
  end

  def test_actions_from_the_bridge_list_every_button
    IosApp.__send__(:actions, "")
assert_equal ["connect\tconnect", "status\tstatus", "neutral\tneutral", "smile\tsmile",
              "joy\tjoy", "surprised\tsurprised", "sad\tsad", "angry\tangry", "led_red\tLED red",
              "led_green\tLED green", "led_blue\tLED blue", "led_yellow\tLED yellow", "led_cyan\tLED cyan",
              "led_magenta\tLED magenta", "led_white\tLED white", "led_off\tLED off", "left\tLeft",
              "center\tCenter", "right\tRight", "up\tUp", "subtitle\tSubtitle", "selftest\tSelftest",
              "amp_volume_down\tAmp volume −", "amp_volume_up\tAmp volume +", "chat\tChat", "auto_start\tAuto start", "auto_step\tAuto step", "auto_stop\tAuto stop",
              "react_start\tReact start", "react_step\tReact step", "react_stop\tReact stop"], @lines
  end

  def test_a_bridge_call_prints_the_action_line
    IosApp.__send__(:joy, "")
    assert_equal ["OK face=joy"], @lines
    assert_equal ["<F:2>\n"], @radio.rx_frames
  end

  def test_connect_from_the_bridge_prints_the_line_the_connect_button_waits_for
    IosApp.__send__(:connect, "")
    assert_equal ["Connected; dRuby pair bound"], @lines
  end

  def test_speak_audio_from_the_bridge_takes_the_synthesised_hex
    IosApp.__send__(:speak_audio, "7f00ff")
    assert_equal ["OK speak_audio bytes=3"], @lines
    assert_equal [], @radio.rx_frames
    assert_equal [[0x7f, 0x00, 0xff]], @radio.speaker.played.map(&:bytes)
  end

  def passing_bridge_lines
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: PassingRadio.new, log_fn: ->(_line) {})
    lines = []
    IosApp.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {}, out: ->(line) { lines << line })
    lines
  end

  def test_a_declared_action_from_the_bridge_runs_without_a_c_frame_around_the_scheduler
    lines = passing_bridge_lines
    IosApp.__send__(:joy, "")
    assert_equal ["OK face=joy"], lines
  end

  def test_a_built_in_action_from_the_bridge_runs_without_a_c_frame_around_the_scheduler
    lines = passing_bridge_lines
    IosApp.__send__(:calibrate, "begin")
    assert_equal ["OK calibrate begin"], lines
  end

  def test_every_action_name_answers_respond_to
    [:connect, :status, :calibrate, :speak_audio, :joy, :led_red, :chat, :auto_start, :auto_step, :auto_stop, :react_start, :react_step, :react_stop].each do |name|
      assert IosApp.respond_to?(name)
    end
  end
end
