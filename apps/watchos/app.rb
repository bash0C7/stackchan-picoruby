App = StackChan.controller do |c|
  c.hold 10_000

  shown = :smile

  auto = StackChan::Controller::AutoDemo.new(
    faces: [:smile, :joy, :surprised, :neutral, :sad, :angry],
    lights: [[:red, :blue, :solid], [:green, :yellow, :blink], [:blue, :cyan, :breathing], [:yellow, :magenta, :solid],
             [:cyan, :white, :blink], [:magenta, :red, :breathing], [:white, :green, :solid]],
    poses: [{ yaw_left: 40, pitch_up: 10 }, { yaw_right: 40, pitch_up: 0 }, { yaw_left: 0, pitch_up: 25 },
            { yaw_right: 20, pitch_up: 15 }, { yaw_left: 20, pitch_up: 5 }, { yaw_left: 0, pitch_up: 0 }]
  )

  c.action(:face, label: "顔をかえる") do |s, a|
    name = a[0] ? a[0].to_sym : (shown == :smile ? :joy : :smile)
    s.face(name)
    shown = name
    "OK face=#{name}"
  end

  c.action(:led_show, label: "LEDを光らせる") do |s, _a|
    [:red, :green, :blue, :yellow, :cyan, :magenta].each do |color|
      s.led(:both, color, mode: :blink)
      sleep_ms 500
    end
    s.led(:both, :off, mode: :off)
    "OK led_show"
  end

  c.action(:head_sweep, label: "ぐるっと") do |s, _a|
    s.servo(yaw_left: 60, time_ms: 500)
    sleep_ms 600
    s.servo(yaw_right: 60, time_ms: 500)
    sleep_ms 600
    s.servo(pitch_up: 40, time_ms: 500)
    sleep_ms 600
    s.servo(yaw_left: 0, pitch_up: 0, time_ms: 400)
    "OK head_sweep"
  end

  c.action(:amp_volume_down, label: "アンプ音量−") { |s, _a| "OK amp_volume=#{s.amp_volume(:down)}" }
  c.action(:amp_volume_up, label: "アンプ音量＋") { |s, _a| "OK amp_volume=#{s.amp_volume(:up)}" }

  c.action(:auto_start, label: "自動スタート") { |s, _a| auto.start(s) }
  c.action(:auto_step, label: "自動ステップ") { |s, _a| auto.step(s) }
  c.action(:auto_stop, label: "自動ストップ") { |s, _a| auto.stop(s) }
end
