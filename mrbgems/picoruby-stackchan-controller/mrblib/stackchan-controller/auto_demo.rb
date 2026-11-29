module StackChan
  class Controller
    class AutoDemo
      SERVO_REST_MS = 3000
      TOUCH_PROMPT  = "頭をなでられたよ"

      def initialize(faces:, lights:, poses:, move_ms: 600, prompts: [], ai_every: nil,
                     clock: -> { Machine.board_millis })
        @faces    = faces
        @lights   = lights
        @poses    = poses
        @move_ms  = move_ms
        @prompts  = prompts
        @ai_every = ai_every
        @clock    = clock
        reset
      end

      def start(s)
        reset
        s.torque(true)
        s.face(:neutral)
        "auto start"
      end

      def step(s)
        @steps += 1
        return chat_step(s) if @ai_every && @steps % @ai_every == 0
        lines = [show(s)]
        lines << move(s) if @clock.call >= @servo_free_at
        lines
      end

      def stop(s)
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
      end

      def chat_step(s)
        prompt = TOUCH_PROMPT
        if !@touched
          prompt = @prompts[@prompt_i % @prompts.size]
          @prompt_i += 1
        end
        reply = s.chat(prompt, speak: false)
        @touched = false
        lines = ["auto chat=#{prompt}"]
        lines << "speak=#{reply}" if reply
        lines
      end

      def show(s)
        left, right, mode = @lights[@light_i % @lights.size]
        face = @faces[@face_i % @faces.size]
        @light_i += 1
        @face_i += 1
        s.led(:left, left, mode: mode)
        s.led(:right, right, mode: mode)
        s.face(face)
        "auto led=#{left}/#{right}/#{mode} face=#{face}"
      end

      def move(s)
        pose = @poses[@pose_i % @poses.size]
        @pose_i += 1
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
