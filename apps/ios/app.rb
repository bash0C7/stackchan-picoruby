App = StackChan.controller do |c|
  c.hold 10_000
  mind = StackChan::Controller::Mind.new(timeout_ms: 10_000, correct_timeout_ms: 4_000, body: true)
  c.voice mind

  faces = [:smile, :joy, :surprised, :neutral, :sad, :angry]
  lights = [[:red, :blue, :solid], [:green, :yellow, :blink], [:blue, :cyan, :breathing], [:yellow, :magenta, :solid],
            [:cyan, :white, :blink], [:magenta, :red, :breathing], [:white, :green, :solid]]
  poses = [{ yaw_left: 40, pitch_up: 10 }, { yaw_right: 40, pitch_up: 0 }, { yaw_left: 0, pitch_up: 25 },
           { yaw_right: 20, pitch_up: 15 }, { yaw_left: 20, pitch_up: 5 }, { yaw_left: 0, pitch_up: 0 }]
  prompts = ["来てくれた人にあいさつして", "いまの気分をひとことで", "Rubyのいいところをひとつ教えて", "このイベントを楽しむコツは？"]
  auto = StackChan::Controller::AutoDemo.new(faces: faces, lights: lights, poses: poses, prompts: prompts,
                                             ai_every: 5, mind: mind)
  react = StackChan::Controller::AutoDemo.new(faces: faces, lights: lights, poses: poses, prompts: prompts,
                                              ai_every: 5, camera: Vision::Camera, mind: mind)

  show = lambda do |s, name|
    s.face(name.to_sym)
    "OK face=#{name}"
  end

  turn = lambda do |s, name, pose|
    detail = s.servo(yaw_left: pose[:yaw_left], yaw_right: pose[:yaw_right], pitch_up: pose[:pitch_up], time_ms: 400)
    "OK head=#{name} #{detail.to_s.chomp}"
  end

  %w[neutral smile joy surprised sad angry].each do |name|
    c.action(name.to_sym, label: name) { |s, _a| show.call(s, name) }
  end

  %w[red green blue yellow cyan magenta white].each do |color|
    c.action("led_#{color}".to_sym, label: "LED #{color}") do |s, _a|
      s.led(:both, color.to_sym, mode: :solid)
      "OK led=both/#{color}/solid"
    end
  end

  c.action(:led_off, label: "LED off") do |s, _a|
    s.led(:both, :off, mode: :off)
    "OK led=both/off/off"
  end

  c.action(:left, label: "Left") { |s, _a| turn.call(s, "left", { yaw_left: 40 }) }
  c.action(:center, label: "Center") { |s, _a| turn.call(s, "center", { yaw_left: 0, pitch_up: 0 }) }
  c.action(:right, label: "Right") { |s, _a| turn.call(s, "right", { yaw_right: 40 }) }
  c.action(:up, label: "Up") { |s, _a| turn.call(s, "up", { pitch_up: 30 }) }

  c.action(:subtitle, label: "Subtitle") do |s, a|
    s.text(a.text)
    "OK subtitle=#{a.text}"
  end

  c.action(:selftest, label: "Selftest") do |s, _a|
    "OK selftest detail=#{s.selftest.inspect}"
  end

  c.action(:amp_volume_down, label: "Amp volume −") { |s, _a| "OK amp_volume=#{s.amp_volume(:down)}" }
  c.action(:amp_volume_up, label: "Amp volume +") { |s, _a| "OK amp_volume=#{s.amp_volume(:up)}" }

  c.action(:chat, label: "Chat") do |s, a|
    reply = s.chat(a.text, speak: false)
    reply ? "speak=#{reply}" : "reply=(none)"
  end

  c.action(:auto_start, label: "Auto start") { |s, _a| auto.start(s) }
  c.action(:auto_step, label: "Auto step") { |s, _a| auto.step(s) }
  c.action(:auto_stop, label: "Auto stop") { |s, _a| auto.stop(s) }
  c.action(:react_start, label: "React start") { |s, _a| react.start(s) }
  c.action(:react_step, label: "React step") { |s, _a| react.step(s) }
  c.action(:react_stop, label: "React stop") { |s, _a| react.stop(s) }

  c.on_touch do |_s, zone|
    auto.touched(zone)
    react.touched(zone)
  end
  c.on_reply { |s, text| s.text(text, face: :smile) }
end
