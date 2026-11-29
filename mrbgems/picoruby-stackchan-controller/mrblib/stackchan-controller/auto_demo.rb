module StackChan
  class Controller
    class AutoDemo
      SERVO_REST_MS = 3000
      TOUCH_PROMPT  = "頭をなでられたよ"
      GREET_PROMPT  = "（カメラに人の顔が映った）目の前に来た人に、あなたから先に話しかけて"
      TEXT_LIMIT    = 80
      FACE_YAW_MAX  = 40
      FACE_PITCH    = 10
      MOUTH_OPEN    = 0.25
      SMILE         = 0.04
      BROW_LOW      = 0.07

      def self.expression(face)
        open  = face[:mouth_open] || 0.0
        smile = face[:smile] || 0.0
        brow  = face[:brow] || 0.0
        return :joy if open >= MOUTH_OPEN && smile >= SMILE
        return :surprised if open >= MOUTH_OPEN
        return :smile if smile >= SMILE
        return :sad if smile <= -SMILE
        return :angry if brow > 0 && brow <= BROW_LOW
        :neutral
      end

      def initialize(faces:, lights:, poses:, move_ms: 600, prompts: [], ai_every: nil, camera: nil,
                     corrector: nil, react_ms: 20_000, clock: -> { Machine.board_millis })
        @faces    = faces
        @lights   = lights
        @poses    = poses
        @move_ms  = move_ms
        @prompts  = prompts
        @ai_every = ai_every
        @camera    = camera
        @corrector = corrector
        @react_ms  = react_ms
        @clock    = clock
        reset
      end

      def start(s)
        reset
        @camera.start if @camera
        s.torque(true)
        s.face(:neutral)
        "auto start"
      end

      def step(s)
        @steps += 1
        snap = @camera ? @camera.snapshot : nil
        mimic = snap && !snap[:faces].empty? ? biggest(snap[:faces]) : nil
        lines = mimic ? [expression_line(mimic)] : []
        seen = snap ? look(s, snap) : nil
        return lines + seen if seen
        return lines + chat_step(s) if @ai_every && @steps % @ai_every == 0
        lines << show(s, mimic)
        lines << move(s) if @clock.call >= @servo_free_at
        lines
      end

      def stop(s)
        @camera.stop if @camera
        s.face(:neutral)
        s.led(:both, :off, mode: :off)
        "auto stop"
      end

      def touched(_zone)
        @touched = true
      end

      private

      def reset
        @steps         = 0
        @face_i        = 0
        @light_i       = 0
        @pose_i        = 0
        @prompt_i      = 0
        @touched       = false
        @servo_free_at = 0
        @react_free_at = 0
        @faces_seen    = 0
        @last_text     = ""
      end

      def look(s, snap)
        faces = snap[:faces]
        arrived = !faces.empty? && @faces_seen == 0
        @faces_seen = faces.size
        return nil if @clock.call < @react_free_at
        text = snap[:text]
        if !text.empty? && text != @last_text
          @last_text = text
          return read(s, text)
        end
        return react(s, GREET_PROMPT, faces) if arrived
        nil
      end

      def read(s, raw)
        @react_free_at = @clock.call + @react_ms
        seen = one_line(raw)[0, TEXT_LIMIT]
        fixed = @corrector ? @corrector.correct(seen) : nil
        fixed = fixed ? one_line(fixed) : ""
        fixed = seen if fixed.empty?
        s.text(fixed)
        lines = ["auto read=#{seen}", "auto fixed=#{fixed}"]
        lines.concat(chat(s, "（カメラに文字が映った）見せてくれた文字は「#{fixed}」。この内容について、あなたの感想をひとこと話して"))
      end

      def one_line(text)
        text.split("\n").join(" / ")
      end

      def react(s, prompt, faces)
        @react_free_at = @clock.call + @react_ms
        lines = []
        lines << turn(s, toward(faces)) if faces && @clock.call >= @servo_free_at
        lines.concat(chat(s, prompt))
      end

      def biggest(faces)
        found = faces[0]
        faces.each { |f| found = f if f[:width] * f[:height] > found[:width] * found[:height] }
        found
      end

      def toward(faces)
        face = biggest(faces)
        offset = ((0.5 - face[:x] - face[:width] / 2.0) * 2 * FACE_YAW_MAX).round
        offset = FACE_YAW_MAX if offset > FACE_YAW_MAX
        offset = -FACE_YAW_MAX if offset < -FACE_YAW_MAX
        offset >= 0 ? { yaw_left: offset, pitch_up: FACE_PITCH } : { yaw_right: -offset, pitch_up: FACE_PITCH }
      end

      def chat_step(s)
        prompt = TOUCH_PROMPT
        if !@touched
          prompt = @prompts[@prompt_i % @prompts.size]
          @prompt_i += 1
        end
        @touched = false
        chat(s, prompt)
      end

      def chat(s, prompt)
        reply = s.chat(prompt, speak: false)
        lines = ["auto chat=#{prompt}"]
        lines << "speak=#{reply}" if reply
        lines
      end

      def show(s, mimic)
        left, right, mode = @lights[@light_i % @lights.size]
        @light_i += 1
        if mimic
          face = AutoDemo.expression(mimic)
        else
          face = @faces[@face_i % @faces.size]
          @face_i += 1
        end
        s.led(:left, left, mode: mode)
        s.led(:right, right, mode: mode)
        s.face(face)
        "auto led=#{left}/#{right}/#{mode} face=#{face}"
      end

      def expression_line(face)
        open = percent(face[:mouth_open])
        smile = percent(face[:smile])
        brow = percent(face[:brow])
        "auto expression=#{AutoDemo.expression(face)} open:#{open} smile:#{smile} brow:#{brow}"
      end

      def percent(value)
        ((value || 0.0) * 100).round
      end

      def move(s)
        pose = @poses[@pose_i % @poses.size]
        @pose_i += 1
        turn(s, pose)
      end

      def turn(s, pose)
        s.servo(yaw_left: pose[:yaw_left], yaw_right: pose[:yaw_right], pitch_up: pose[:pitch_up], time_ms: @move_ms)
        @servo_free_at = @clock.call + @move_ms + SERVO_REST_MS
        parts = []
        parts << "yaw_left=#{pose[:yaw_left]}"   if pose[:yaw_left]
        parts << "yaw_right=#{pose[:yaw_right]}" if pose[:yaw_right]
        parts << "pitch_up=#{pose[:pitch_up]}"   if pose[:pitch_up]
        "auto servo=#{parts.join(' ')}"
      end
    end
  end
end
