class ControllerDslTest < Picotest::Test
  TICK_MS = 250

  class StubVoice
    def synthesize(_text, _gain = nil, _rate = nil)
      nil
    end

    def respond(_text, _state)
      "hello"
    end
  end

  class DropOnDrbRadio < FakeRobotRadio
    def before_drx_write(value)
      return :continue unless value.include?("echo")
      drop_link(event: true)
      :drop
    end
  end

  def app(hold: 10_000)
    seen = { touch: [], reply: [], every: [] }
    @seen = seen
    StackChan.controller do |c|
      c.hold hold
      c.action(:face, label: "Face") { |s, a| s.face(a[0].to_sym); "OK face=#{a[0]}" }
      c.action(:chatty) { |s, a| s.chat(a[0], speak: false) }
      c.action(:probe) { |s, _a| s.remote(:echo, "x") }
      c.action(:parse, flags: ["no-speak"]) { |_s, a| [a[0].inspect, a.flag?("no-speak").inspect, a.text] }
      c.on_touch { |_s, zone| seen[:touch] << zone }
      c.on_reply { |_s, text| seen[:reply] << text }
      c.every(1000) { |_s| seen[:every] << FakeClock.now }
    end
  end

  class GateVoice < StubVoice
    def initialize
      @gate = Task::Queue.new
    end

    def open
      @gate.push(true)
    end

    def respond(_text, _state)
      @gate.pop
      "hello"
    end
  end

  class GainVoice < StubVoice
    attr_reader :gains

    def initialize
      @gains = []
    end

    def synthesize(_text, gain = nil, _rate = nil)
      @gains << gain
      "\x7f\x7f"
    end
  end

  def wire(controller, radio: nil, voice: StubVoice.new)
    FakeClock.reset(0)
    @radio = radio || FakeRobotRadio.new
    @central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: @radio, log_fn: ->(_line) {})
    @logs = []
    @lines = []
    logs = @logs
    lines = @lines
    @daemon = controller.wire(central: @central, voice: voice, clock: -> { FakeClock.now },
                              log: ->(line) { logs << line }, out: ->(line) { lines << line })
    controller
  end

  def setup
    @app = wire(app)
  end

  def tick_until(t)
    while FakeClock.now < t
      sleep_ms TICK_MS
      @app.tick
    end
  end

  def builder_error(&blk)
    StackChan.controller(&blk)
    nil
  rescue ArgumentError => e
    e.message
  end

  def test_controller_returns_a_controller
    assert_equal StackChan::Controller, app.class
  end

  def test_controller_without_a_block_raises
    assert_raise(ArgumentError, "StackChan.controller needs a block") { StackChan.controller }
  end

  def test_wire_returns_the_daemon
    assert_equal StackChan::Controller::Daemon, @daemon.class
  end

  def test_an_action_writes_its_frames_and_answers_its_block_value
    assert_equal({ status: :ok, out: "OK face=joy", message: nil }, @app.act(:face, ["joy"]))
    assert_equal ["<F:2>\n"], @radio.rx_frames
  end

  def test_an_action_name_given_as_a_string_is_the_same_action
    assert_equal :ok, @app.act("face", ["sad"])[:status]
    assert_equal ["<F:4>\n"], @radio.rx_frames
  end

  def test_actions_lists_the_button_built_ins_then_the_declared_actions_in_order
    assert_equal [[:connect, nil], [:status, nil], [:face, "Face"], [:chatty, nil], [:probe, nil], [:parse, nil]], @app.actions
    assert_equal @app.actions, @daemon.actions
  end

  def test_actions_from_the_bridge_prints_one_name_and_label_line_per_action
    assert_equal @app.actions, @app.__send__(:actions, "")
    assert_equal ["connect\tconnect", "status\tstatus", "face\tFace", "chatty\tchatty", "probe\tprobe",
                  "parse\tparse"], @lines
  end

  def test_actions_from_ruby_prints_nothing
    @app.actions
    assert_equal [], @lines
  end

  def test_on_touch_runs_for_a_touch_while_held
    @app.act(:face, ["joy"])
    @radio.touch(1)
    tick_until(FakeClock.now + 1_000)
    assert_equal [:right], @seen[:touch]
  end

  def test_on_reply_sees_the_voice_reply
    assert_equal({ status: :ok, out: "hello", message: nil }, @app.act(:chatty, ["hi"]))
    assert_equal ["hello"], @seen[:reply]
  end

  def test_every_runs_while_held
    @app.act(:face, ["joy"])
    t0 = FakeClock.now
    tick_until(t0 + 2_600)
    assert_true @seen[:every].size >= 1
    assert_true @seen[:every].first <= t0 + 1_250
  end

  def test_hold_sets_when_keepalive_stops
    @app = wire(app(hold: 3_000))
    @app.act(:face, ["joy"])
    tick_until(FakeClock.now + 3_000)
    assert_equal "quiet", @daemon.status[:link]
    assert_equal 3_000, @daemon.status[:hold_ms]
    @app = wire(app(hold: 10_000))
    @app.act(:face, ["joy"])
    tick_until(FakeClock.now + 3_000)
    assert_equal "held", @daemon.status[:link]
  end

  def test_a_stored_voice_answers_chat_when_wire_gets_none
    controller = StackChan.controller do |c|
      c.voice StubVoice.new
      c.action(:chatty) { |s, a| s.chat(a[0], speak: false) }
    end
    FakeClock.reset(0)
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: FakeRobotRadio.new, log_fn: ->(_line) {})
    controller.wire(central: central, clock: -> { FakeClock.now }, log: ->(_line) {}, out: ->(_line) {})
    assert_equal({ status: :ok, out: "hello", message: nil }, controller.act(:chatty, ["hi"]))
  end

  def test_a_voice_given_to_wire_wins_over_the_stored_one
    stored = StubVoice.new
    given = StubVoice.new
    given.define_singleton_method(:respond) { |_text, _state| "given" }
    controller = StackChan.controller do |c|
      c.voice stored
      c.action(:chatty) { |s, a| s.chat(a[0], speak: false) }
    end
    FakeClock.reset(0)
    central = StackChan::Controller::Central.new(name_prefix: "StackChan", radio: FakeRobotRadio.new, log_fn: ->(_line) {})
    controller.wire(central: central, voice: given, clock: -> { FakeClock.now }, log: ->(_line) {}, out: ->(_line) {})
    assert_equal({ status: :ok, out: "given", message: nil }, controller.act(:chatty, ["hi"]))
  end

  def test_voice_needs_an_object_that_responds_to_respond
    assert_equal "voice: must respond to respond, got \"x\"", builder_error { |c| c.voice "x" }
  end


  def test_an_action_named_like_a_built_in_is_rejected
    StackChan::Controller::BUILTINS.each do |name|
      assert_equal "action: #{name.inspect} is a built-in action", builder_error { |c| c.action(name) { |_s, _a| } }
    end
  end

  def test_an_action_named_like_a_controller_method_is_rejected
    [:tick, :wire, :serve, :act, :actions].each do |name|
      assert_equal "action: #{name.inspect} is already a method of the controller",
                   builder_error { |c| c.action(name) { |_s, _a| } }
    end
  end

  def test_an_action_declared_twice_is_rejected
    assert_equal "action: :face is already declared",
                 builder_error { |c| c.action(:face) { |_s, _a| }; c.action(:face) { |_s, _a| } }
  end

  def test_an_action_name_that_is_not_a_symbol_is_rejected
    assert_equal "action: name must be a Symbol, got \"face\"", builder_error { |c| c.action("face") { |_s, _a| } }
  end

  def test_hold_and_every_need_a_positive_integer
    assert_equal "hold: must be a positive Integer of ms, got 0", builder_error { |c| c.hold 0 }
    assert_equal "hold: must be a positive Integer of ms, got \"10\"", builder_error { |c| c.hold "10" }
    assert_equal "every: period must be a positive Integer of ms, got -1", builder_error { |c| c.every(-1) { |_s| } }
  end

  def test_each_handler_kind_needs_a_block
    assert_equal "action needs a block", builder_error { |c| c.action(:face) }
    assert_equal "on_touch needs a block", builder_error { |c| c.on_touch }
    assert_equal "on_reply needs a block", builder_error { |c| c.on_reply }
    assert_equal "every needs a block", builder_error { |c| c.every(1000) }
  end

  def test_an_undeclared_name_is_unknown_and_touches_nothing
    assert_equal :unknown, @app.act(:nope, [])[:status]
    assert_equal 0, @radio.connect_and_discover_calls
  end

  def test_a_busy_robot_answers_busy
    @radio.advertising = false
    assert_equal({ status: :busy, out: nil, message: StackChan::Controller::Link::BUSY_MESSAGE }, @app.act(:face, ["joy"]))
    assert_equal "busy", @daemon.status[:link]
  end

  def test_a_druby_call_nobody_answers_is_an_error_and_the_next_action_still_runs
    result = @app.act(:probe, [])
    assert_equal :error, result[:status]
    assert_true result[:message].include?("not exposed")
    assert_equal :ok, @app.act(:face, ["joy"])[:status]
  end

  def test_a_druby_call_whose_link_drops_is_an_error_and_releases_the_link
    @app = wire(app, radio: DropOnDrbRadio.new)
    result = @app.act(:probe, [])
    assert_equal :error, result[:status]
    assert_equal "released", @daemon.status[:link]
    assert_equal :ok, @app.act(:face, ["joy"])[:status]
    assert_equal 2, @radio.connect_and_discover_calls
  end

  def test_an_action_block_error_is_an_error_result
    broken = wire(StackChan.controller { |c| c.action(:boom) { |_s, _a| raise "boom" } })
    assert_equal({ status: :error, out: nil, message: "boom" }, broken.act(:boom, []))
  end

  def test_send_of_an_action_name_prints_its_line_and_returns_the_result
    result = @app.__send__(:face, "joy")
    assert_equal :ok, result[:status]
    assert_equal ["<F:2>\n"], @radio.rx_frames
    assert_equal ["OK face=joy"], @lines
  end

  def test_send_of_an_action_prints_busy
    @radio.advertising = false
    @app.__send__(:face, "joy")
    assert_equal ["busy: #{StackChan::Controller::Link::BUSY_MESSAGE}"], @lines
  end

  def test_send_of_an_action_prints_error
    @app.__send__(:probe, nil)
    assert_equal 1, @lines.size
    assert_true @lines[0].start_with?("error: ")
  end

  def test_send_prints_a_hash_as_key_value_pairs
    @app.__send__(:status, "")
    assert_true @lines[0].start_with?("link=released connects=0 releases=0 ")
    assert_true @lines[0].include?(" ble_connected=false ")
  end

  def test_the_controller_responds_to_action_names_only
    assert_true @app.respond_to?(:face)
    assert_true @app.respond_to?(:speak_audio)
    assert_false @app.respond_to?(:nope)
    assert_raise(NoMethodError) { @app.nope }
  end

  def test_send_of_tick_runs_one_tick
    @app.act(:face, ["joy"])
    @radio.touch(0)
    sleep_ms 1_000
    @app.__send__(:tick, "")
    assert_equal [:back], @seen[:touch]
  end

  def test_speak_audio_takes_hex
    assert_equal "OK speak_audio bytes=2", @app.__send__(:speak_audio, "7f7f")[:out]
    assert_equal [], @radio.rx_frames
    assert_equal [[0x7f, 0x7f]], @radio.speaker.played.map(&:bytes)
  end

  def test_speak_audio_takes_raw_bytes
    assert_equal :ok, @app.act(:speak_audio, ["\x01 \xff"])[:status]
    assert_equal [[0x01, 0x20, 0xff]], @radio.speaker.played.map(&:bytes)
  end

  def settle
    i = 0
    while i < 200
      Task.pass
      i += 1
    end
  end

  def test_a_session_call_from_a_task_connects_and_takes_the_link_like_an_action
    session = @daemon.session
    task = Task.new { session.face(:joy) }
    settle
    assert_equal :DORMANT, task.status
    assert_nil task.value
    assert_equal ["<F:2>\n"], @radio.rx_frames
  end

  class OrderRadio < FakeRobotRadio
    attr_reader :order

    def initialize
      super
      @order = []
    end

    def write_value_of_characteristic_without_response(conn_handle, handle, value)
      frames = rx_frames.size
      @order << :begin if value.include?("audio_begin")
      @order << :chunk if value.include?("audio_chunk")
      @order << :play if value.include?("audio_play")
      ok = super
      @order << :command if rx_frames.size > frames
      ok
    end
  end

  class DropOnChunkRadio < OrderRadio
    def before_drx_write(value)
      return :continue if @dropped_once || !value.include?("audio_chunk")
      @dropped_once = true
      drop_link(event: true)
      :drop
    end
  end

  def clip_hex(byte, chunks)
    byte * (StackChan::Controller::Session::AUDIO_CHUNK * chunks)
  end

  def wait_audio
    i = 0
    while i < 40
      settle
      sleep_ms 500
      i += 1
    end
  end

  def test_speak_audio_from_later_answers_after_the_clip_has_played
    @app.later("1 speak_audio 7f7f")
    wait_audio
    @app.results("")
    assert_equal ["=1", "OK speak_audio bytes=2"], @lines
    assert_equal [[0x7f, 0x7f]], @radio.speaker.played.map(&:bytes)
  end

  def test_play_audio_is_not_an_action
    @app.later("2 play_audio 7f7f")
    settle
    @app.results("")
    assert_equal ["=2", "error: unknown action: play_audio"], @lines
  end

  def test_a_command_from_another_task_goes_between_audio_chunks
    @app = wire(app, radio: OrderRadio.new)
    @app.__send__(:connect, "")
    session = @daemon.session
    @app.later("1 speak_audio #{clip_hex('7f', 3)}")
    Task.new { session.face(:joy) }
    settle
    order = @radio.order
    assert_true order.index(:begin) < order.index(:command)
    assert_true order.index(:command) < order.index(:play)
  end

  def test_two_clips_sent_at_once_do_not_mix_their_chunks
    @app = wire(app, radio: OrderRadio.new)
    @app.__send__(:connect, "")
    @app.later("1 speak_audio #{clip_hex('7f', 2)}")
    @app.later("2 speak_audio #{clip_hex('01', 2)}")
    wait_audio
    assert_equal [:begin, :chunk, :chunk, :play, :begin, :chunk, :chunk, :play], @radio.order.select { |o| o != :command }
    assert_equal [0x7f, 0x01], @radio.speaker.played.map { |clip| clip.bytes.first }
  end

  def test_a_clip_whose_link_drops_while_it_is_sent_does_not_hold_back_the_next_clip
    @app = wire(app, radio: DropOnChunkRadio.new)
    @app.__send__(:connect, "")
    @app.later("1 speak_audio #{clip_hex('7f', 2)}")
    wait_audio
    @app.later("2 speak_audio #{clip_hex('01', 2)}")
    wait_audio
    assert_equal [0x01], @radio.speaker.played.map { |clip| clip.bytes.first }
  end

  def test_later_prints_nothing_and_results_prints_the_finished_action_once
    @app.later("7 face joy")
    assert_equal [], @lines
    settle
    @app.results("")
    assert_equal ["=7", "OK face=joy"], @lines
    @app.results("")
    assert_equal ["=7", "OK face=joy"], @lines
  end

  def test_actions_from_later_leave_no_task_behind_once_their_results_are_read
    GC.start
    before = ObjectSpace.count_objects[:T_DATA]
    i = 0
    while i < 20
      @app.later("#{i} face joy")
      settle
      @app.results("")
      i += 1
    end
    GC.start
    assert_true ObjectSpace.count_objects[:T_DATA] - before <= 1
  end

  def test_later_passes_the_rest_of_the_line_as_the_argument
    @app.later("8 parse hello  world")
    settle
    @app.results("")
    assert_equal ["=8", "\"hello\"", "false", "hello  world"], @lines
    @app.later("9 status")
    settle
    @app.results("")
    assert_equal "=9", @lines[4]
    assert_true @lines[5].start_with?("link=")
  end

  def test_later_prints_busy_and_error_lines_of_the_action
    @radio.advertising = false
    @app.later("3 face joy")
    @app.later("4 nothing")
    settle
    @app.results("")
    assert_equal ["=3", "busy: #{StackChan::Controller::Link::BUSY_MESSAGE}", "=4", "error: unknown action: nothing"], @lines
  end

  def test_an_action_from_later_finishes_while_a_chat_from_later_thinks
    voice = GateVoice.new
    @app = wire(app, voice: voice)
    @app.later("1 chatty hi")
    @app.later("2 face joy")
    settle
    @app.results("")
    assert_equal ["=2", "OK face=joy"], @lines
    voice.open
    settle
    @app.results("")
    assert_equal ["=2", "OK face=joy", "=1", "hello"], @lines
  end

  def test_amp_volume_sets_the_robot_amp_in_db
    assert_equal "OK amp_volume=-6", @app.act(:amp_volume, ["-6"])[:out]
    assert_equal(-6, @radio.speaker.volume_db)
    assert_equal "OK amp_volume=-6", @app.act(:amp_volume, [])[:out]
  end

  def test_amp_volume_from_the_bridge_takes_a_string
    assert_equal "OK amp_volume=-4.5", @app.__send__(:amp_volume, "-4.5")[:out]
  end

  def test_amp_volume_down_and_up_move_3_db_and_stop_at_the_ends
    @app.act(:amp_volume, ["-1"])
    assert_equal "OK amp_volume=-4", @app.act(:amp_volume, ["down"])[:out]
    assert_equal "OK amp_volume=-1", @app.act(:amp_volume, ["up"])[:out]
    assert_equal "OK amp_volume=0", @app.act(:amp_volume, ["up"])[:out]
    @app.act(:amp_volume, ["-95"])
    assert_equal "OK amp_volume=-96", @app.act(:amp_volume, ["down"])[:out]
  end

  def test_amp_volume_that_is_not_a_number_or_a_direction_is_an_error
    assert_equal :error, @app.act(:amp_volume, ["loud"])[:status]
  end

  def test_voice_gain_is_the_sample_gain_say_synthesizes_with
    voice = GainVoice.new
    @app = wire(StackChan.controller { |c| c.action(:say) { |s, a| s.say(a.text) } }, voice: voice)
    @app.act(:say, ["a"])
    assert_equal "OK voice_gain=0.04", @app.act(:voice_gain, ["0.04"])[:out]
    @app.act(:say, ["b"])
    assert_equal [nil, 0.04], voice.gains
    assert_equal "OK voice_gain=0.04", @app.act(:voice_gain, [])[:out]
  end

  def test_voice_gain_without_a_value_set_is_the_voice_default
    assert_equal "OK voice_gain=default", @app.act(:voice_gain, [])[:out]
  end

  def test_voice_gain_outside_0_to_1_is_an_error
    assert_equal :error, @app.act(:voice_gain, ["1.5"])[:status]
    assert_equal :error, @app.act(:voice_gain, ["x"])[:status]
  end

  def test_status_does_not_touch_the_link
    result = @app.act(:status, [])
    assert_equal :ok, result[:status]
    assert_equal "released", result[:out][:link]
    assert_equal 0, @radio.connect_and_discover_calls
  end

  def test_connect_connects_once
    assert_equal({ status: :ok, out: "Connected; dRuby pair bound", message: nil }, @app.act(:connect, []))
    assert_equal 1, @daemon.status[:connects]
    assert_equal [], @radio.rx_frames
  end

  def test_calibrate_phases
    assert_equal :ok, @app.act(:calibrate, ["begin"])[:status]
    assert_equal({ yaw_raw: 482, pitch_raw: 633 }, @app.act(:calibrate, ["sample", "3"])[:out])
    assert_equal :ok, @app.act(:calibrate, ["end"])[:status]
    assert_equal ["<torque:off>\n", "<read:pos>\n", "<read:pos>\n", "<read:pos>\n", "<torque:on>\n"], @radio.rx_frames
    assert_equal :error, @app.act(:calibrate, ["bogus"])[:status]
  end

  def test_a_declared_flag_before_the_text_is_a_flag
    assert_equal ["\"hi\"", "true", "hi"], @app.act(:parse, ["--no-speak", "hi"])[:out]
  end

  def test_a_declared_flag_after_the_text_is_a_flag
    assert_equal ["\"hi\"", "true", "hi"], @app.act(:parse, ["hi", "--no-speak"])[:out]
  end

  def test_an_undeclared_option_takes_the_next_word
    assert_equal ["nil", "false", ""], @app.act(:parse, ["--x", "joy"])[:out]
    assert_equal :error, @app.act(:face, ["--x", "joy"])[:status]
  end

  def test_a_bridge_string_is_one_text
    assert_equal ["\"hello\"", "false", "hello  world"], @app.act(:parse, "hello  world")[:out]
  end

  def test_asking_for_an_undeclared_flag_raises
    a = StackChan::Controller::Args.new(["hi", "--loud"])
    assert_raise(ArgumentError, "flag?: --loud is not a declared flag") { a.flag?("loud") }
  end

  def test_args_key_equals_value
    a = StackChan::Controller::Args.new(["--time=500", "hi"])
    assert_equal 500, a.int("time")
    assert_equal "hi", a[0]
  end

  def test_args_text
    assert_equal "hello  world", StackChan::Controller::Args.new("hello  world").text
    assert_equal "hello world", StackChan::Controller::Args.new(["hello", "world", "--gain", "2"]).text
    assert_equal "", StackChan::Controller::Args.new(nil).text
  end

  def test_an_action_named_like_a_kernel_method_is_rejected
    [:puts, :sleep_ms].each do |name|
      assert_equal "action: #{name.inspect} is already a method of the controller",
                   builder_error { |c| c.action(name) { |_s, _a| } }
    end
  end

  def test_no_built_in_is_a_real_method_of_the_controller
    StackChan::Controller::BUILTINS.each do |name|
      assert_false StackChan::Controller.method_defined?(name)
    end
  end

  def test_flags_must_be_an_array_of_strings
    assert_equal "action: flags must be an Array of Strings, got [:x]",
                 builder_error { |c| c.action(:a, flags: [:x]) { |_s, _a| } }
    assert_equal "action: flags must be an Array of Strings, got \"x\"",
                 builder_error { |c| c.action(:a, flags: "x") { |_s, _a| } }
  end

  def test_label_must_be_a_string
    assert_equal "action: label must be a String, got 1", builder_error { |c| c.action(:a, label: 1) { |_s, _a| } }
  end

  def test_an_unwired_controller_wires_the_platform_central_on_first_use
    fresh = StackChan.controller { |c| c.action(:a) { |_s, _a| } }
    fresh.tick
    assert_equal "released", fresh.act(:status, [])[:out][:link]
    assert_equal :busy, fresh.act(:a, [])[:status]
  end

  def test_speak_audio_takes_raw_bytes_even_when_they_look_like_hex
    assert_equal "OK speak_audio bytes=4", @app.act(:speak_audio, ["7f7f"])[:out]
    assert_equal [[0x37, 0x66, 0x37, 0x66]], @radio.speaker.played.map(&:bytes)
  end

  def test_speak_audio_from_the_bridge_that_is_not_hex_is_an_error
    assert_equal :error, @app.__send__(:speak_audio, "zz")[:status]
    assert_equal [], @radio.rx_frames
  end

  def test_args_positionals_and_options
    a = StackChan::Controller::Args.new(["hi", "--gain", "1.5", "--rate", "200", "--no-speak"], flags: ["no-speak", "loud"])
    assert_equal "hi", a[0]
    assert_equal 1, a.size
    assert_equal 1.5, a.float("gain")
    assert_equal 200, a.int("rate")
    assert_true a.flag?("no-speak")
    assert_false a.flag?("loud")
    assert_nil a.opt("time")
    assert_nil a.int("time")
  end

  def test_args_from_a_string_or_nil
    assert_equal ["both", "green", "solid"], [0, 1, 2].map { |i| StackChan::Controller::Args.new("both green solid")[i] }
    assert_equal 0, StackChan::Controller::Args.new(nil).size
    assert_equal 0, StackChan::Controller::Args.new("").size
  end
end
