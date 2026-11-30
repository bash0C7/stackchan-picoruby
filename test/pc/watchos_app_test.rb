class WatchosAppTest < Picotest::Test
  PATH = "/tmp/_watchos_app_test_app.rb"

  def setup
    FakeClock.reset(0)
    src = File.open("#{ENV['STACKCHAN_REPO_ROOT']}/apps/watchos/app.rb", "r") { |f| f.read }
    File.open(PATH, "w") { |f| f.write(src.sub("App = ", "WatchosApp = ")) }
    load PATH
    @radio = FakeRobotRadio.new
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: @radio, log_fn: ->(_line) {})
    @lines = []
    lines = @lines
    @daemon = WatchosApp.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {},
                              out: ->(line) { lines << line })
  end

  def ok(out)
    { status: :ok, out: out, message: nil }
  end

  def test_face_without_a_name_toggles_joy_and_smile
    assert_equal ok("OK face=joy"), @daemon.act("face", "")
    assert_equal ok("OK face=smile"), @daemon.act("face", "")
    assert_equal ok("OK face=joy"), @daemon.act("face", "")
    assert_equal ["<F:2>\n", "<F:1>\n", "<F:2>\n"], @radio.rx_frames
  end

  def test_face_with_a_name_shows_it_and_the_toggle_goes_on_from_it
    assert_equal ok("OK face=smile"), @daemon.act("face", "smile")
    assert_equal ok("OK face=joy"), @daemon.act("face", "")
    assert_equal ["<F:1>\n", "<F:2>\n"], @radio.rx_frames
  end

  def test_led_show_blinks_six_colours_then_goes_dark
    assert_equal ok("OK led_show"), @daemon.act("led_show", "")
    assert_equal ["<L:1,R:255,G:0,B:0,S:B,M:b>\n", "<L:1,R:0,G:255,B:0,S:B,M:b>\n", "<L:1,R:0,G:0,B:255,S:B,M:b>\n",
                  "<L:1,R:255,G:255,B:0,S:B,M:b>\n", "<L:1,R:0,G:255,B:255,S:B,M:b>\n", "<L:1,R:255,G:0,B:255,S:B,M:b>\n",
                  "<L:1,R:0,G:0,B:0,S:B,M:o>\n"], @radio.rx_frames
  end

  def test_head_sweep_goes_left_right_up_and_back
    assert_equal ok("OK head_sweep"), @daemon.act("head_sweep", "")
    assert_equal ["<YL:60,T:500>\n", "<YR:60,T:500>\n", "<PU:40,T:500>\n", "<YL:0,PU:0,T:400>\n"], @radio.rx_frames
  end

  def test_no_button_answers_an_error_to_a_bare_tap
    WatchosApp.__send__(:actions, "")
    names = @lines.map { |l| l.split("\t")[0] } - %w[connect status]
    @lines.clear
    failing = names.select do |name|
      reply = @daemon.act(name, "")
      reply[:status] != :ok || reply[:out].to_s.start_with?("error")
    end
    assert_equal [], failing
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
    WatchosApp.__send__(:auto_start, "")
    @lines.clear
    WatchosApp.__send__(:auto_step, "")
    assert_equal ["auto led=red/blue/solid face=smile", "auto servo=yaw_left=40 pitch_up=10"], @lines
  end

  def test_auto_steps_never_ask_a_model_and_the_head_rests_between_moves
    @daemon.act("auto_start", "")
    results = []
    10.times do
      FakeClock.sleep(1_500)
      results << @daemon.act("auto_step", "")[:out]
    end
    assert_equal [], results.flatten.select { |l| l.start_with?("auto chat") || l.start_with?("speak=") }
    assert_equal 4, results.flatten.select { |l| l.start_with?("auto servo") }.size
  end

  def test_auto_stop_shows_neutral_and_turns_the_leds_off
    assert_equal ok("auto stop"), @daemon.act("auto_stop", "")
    assert_equal ["<F:0>\n", "<L:1,R:0,G:0,B:0,S:B,M:o>\n"], @radio.rx_frames
  end

  def test_the_app_holds_the_link_for_ten_seconds
    assert_equal 10_000, WatchosApp.hold_ms
  end

  def test_amp_volume_buttons_step_the_robot_amp_by_3_db
    assert_equal ok("OK amp_volume=-3"), @daemon.act("amp_volume_down", "")
    assert_equal(-3, @radio.speaker.volume_db)
    assert_equal ok("OK amp_volume=0"), @daemon.act("amp_volume_up", "")
  end

  def test_actions_from_the_bridge_list_every_button
    WatchosApp.__send__(:actions, "")
    assert_equal ["connect\tconnect", "status\tstatus", "face\t顔をかえる", "led_show\tLEDを光らせる",
                  "head_sweep\tぐるっと", "amp_volume_down\tアンプ音量−", "amp_volume_up\tアンプ音量＋",
                  "auto_start\t自動スタート", "auto_step\t自動ステップ",
                  "auto_stop\t自動ストップ"], @lines
  end

  def test_a_bridge_call_prints_the_action_line
    WatchosApp.__send__(:face, "smile")
    assert_equal ["OK face=smile"], @lines
    assert_equal ["<F:1>\n"], @radio.rx_frames
  end

  def test_speak_audio_from_the_bridge_takes_hex
    WatchosApp.__send__(:speak_audio, "7f7f")
    assert_equal ["OK speak_audio bytes=2"], @lines
    assert_equal [], @radio.rx_frames
    assert_equal [[0x7f, 0x7f]], @radio.speaker.played.map(&:bytes)
  end

  def passing_bridge_lines
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: PassingRadio.new, log_fn: ->(_line) {})
    lines = []
    WatchosApp.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {}, out: ->(line) { lines << line })
    lines
  end

  def test_a_declared_action_from_the_bridge_runs_without_a_c_frame_around_the_scheduler
    lines = passing_bridge_lines
    WatchosApp.__send__(:face, "joy")
    assert_equal ["OK face=joy"], lines
  end

  def test_a_built_in_action_from_the_bridge_runs_without_a_c_frame_around_the_scheduler
    lines = passing_bridge_lines
    WatchosApp.__send__(:calibrate, "begin")
    assert_equal ["OK calibrate begin"], lines
  end

  def test_every_action_name_answers_respond_to
    [:connect, :status, :calibrate, :speak_audio, :face, :auto_start, :auto_step, :auto_stop].each do |name|
      assert WatchosApp.respond_to?(name)
    end
  end
end
