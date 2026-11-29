App = StackChan.controller do |c|
  c.hold 10_000

  c.action(:face) do |s, a|
    s.face(a[0].to_sym)
    "OK face=#{a[0]}"
  end

  c.action(:led) do |s, a|
    next "led: side color mode required" if a.size < 3
    s.led(a[0].to_sym, a[1].to_sym, mode: a[2].to_sym)
    "OK led=#{a[0]}/#{a[1]}/#{a[2]}"
  end

  c.action(:servo) do |s, a|
    detail = s.servo(yaw_left: a.int("yaw-left"), yaw_right: a.int("yaw-right"), pitch_up: a.int("pitch-up"),
                     time_ms: a.int("time"), velocity: a.int("velocity"))
    "servo detail=#{detail.inspect}"
  end

  c.action(:torque) do |s, a|
    on = a[0] == "on"
    s.torque(on)
    "OK torque=#{on ? 'on' : 'off'}"
  end

  c.action(:selftest) do |s, _a|
    "OK selftest detail=#{s.selftest.inspect}"
  end

  c.action(:say) do |s, a|
    s.say(a.text, gain: a.float("gain"), rate: a.int("rate"))
  end

  c.action(:chat, flags: ["no-speak"]) do |s, a|
    reply = s.chat(a.text, speak: !a.flag?("no-speak"))
    reply ? "reply=#{reply}" : "reply=(none)"
  end

  c.on_reply { |s, text| s.text(text, face: :smile) }
end
