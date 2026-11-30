module StackChan
  class Controller
    class Session
      AUDIO_CHUNK         = 2048
      AUDIO_POLL_MS       = 500
      AUDIO_TAIL_MS       = 400
      AUDIO_MARGIN_MS     = 600
      AUDIO_YIELD_MS      = 10
      AMP_STEP_DB         = 3
      AMP_MIN_DB          = -96

      attr_reader :state
      attr_accessor :fallback_audio, :voice_gain

      def initialize(central:, engine:, voice: nil, log:)
        @central        = central
        @engine         = engine
        @voice          = voice
        @log            = log
        @state          = { last_face: nil, last_say: nil, last_heard: nil, last_action: nil }
        @fallback_audio = nil
        @voice_gain     = nil
        @uploading      = false
      end

      def amp_volume(level = nil)
        db = @engine.linked do
          if level == :down || level == :up
            now = @central.amp_volume(nil)
            now.nil? ? nil : @central.amp_volume(step(now, level))
          else
            @central.amp_volume(level)
          end
        end
        record(:amp_volume)
        db
      end

      def face(name)
        @engine.linked { @central.send { |b| b.face(name.to_sym) } }
        record(:face, last_face: name.to_s)
        nil
      end

      def led(side, color, mode: :solid)
        @engine.linked { @central.send { |b| b.led(color, side: side, mode: mode) } }
        record(:led)
        nil
      end

      def servo(yaw_left: nil, yaw_right: nil, pitch_up: nil, time_ms: nil, velocity: nil)
        detail = @engine.linked do
          @central.send do |b|
            b.head(yaw_left: yaw_left, yaw_right: yaw_right, pitch_up: pitch_up, time_ms: time_ms, velocity: velocity)
          end
          @central.last_detail_frame
        end
        record(:servo)
        detail
      end

      def torque(on)
        @engine.linked { @central.send { |b| b.torque(on: on) } }
        record(:torque)
        nil
      end

      def selftest
        detail = @engine.linked do
          @central.send { |b| b.selftest }
          @central.last_detail_frame
        end
        record(:selftest)
        detail
      end

      def read_pos
        detail = @engine.linked do
          @central.send { |b| b.read_pos }
          @central.last_detail_frame
        end
        parsed = Calibration.parse_raw_detail(detail.to_s)
        raise DeviceError, Calibration::UNKNOWN_POSITION if parsed[:yaw_raw].nil? || parsed[:pitch_raw].nil?
        parsed
      end

      def text(s, face: nil)
        index = face.is_a?(Symbol) ? Stackchan::BLE::FrameCodec::FACE_INDICES.fetch(face) : face
        @engine.linked { @central.raw_send(Stackchan::AI::FrameText.build(face_index: index, text: s)) }
        nil
      end

      def speak_audio(ulaw)
        @engine.linked do
          @engine.unlocked { sleep_ms AUDIO_YIELD_MS } while @uploading
          n = ulaw.bytesize
          @uploading = true
          begin
            @central.audio_begin(n)
            i = 0
            while i < n
              @engine.unlocked { sleep_ms AUDIO_YIELD_MS } if i > 0
              @central.audio_chunk(ulaw.byteslice(i, AUDIO_CHUNK))
              i += AUDIO_CHUNK
            end
            @central.audio_play
          ensure
            @uploading = false
          end
          @engine.unlocked { sleep_ms((n / 8) + AUDIO_TAIL_MS + AUDIO_MARGIN_MS) }
          limit = @central.audio_done_timeout_ms(n)
          waited = 0
          until @central.audio_done?
            raise TimeoutError, "<audio_done> timeout" if waited >= limit
            @engine.unlocked { sleep_ms AUDIO_POLL_MS }
            waited += AUDIO_POLL_MS
          end
        end
        nil
      end

      def say(text, gain: nil, rate: nil)
        v = voice
        @engine.linked do
          @log.call("[checkpoint] synth_start")
          ulaw = @engine.unlocked { v.synthesize(text, gain || @voice_gain, rate) }
          @log.call("[checkpoint] synth_done bytes=#{ulaw ? ulaw.bytesize : 0}")
          @central.raw_send(Stackchan::AI::FrameText.build(face_index: nil, text: text))
          @log.call("[checkpoint] subtitle_write_done")
          speak_audio(ulaw) if ulaw
          record(:say, last_say: text)
          ulaw ? "OK say bytes=#{ulaw.bytesize}" : "NG say: synthesis failed or timed out"
        end
      end

      def chat(text, speak: true)
        v = voice
        @engine.linked do
          heard = @state.dup
          reply = @engine.unlocked { v.respond(text, heard) }
          record(:chat, last_heard: text)
          if reply
            @engine.reply_handlers.each { |h| h.call(self, reply) }
            say(reply) if speak
          elsif speak && @fallback_audio
            speak_audio(@fallback_audio)
          end
          reply
        end
      end

      def remote(msg, *args)
        lines = @engine.linked { @central.call_front(msg.to_sym, args) }
        record(:remote)
        lines
      end

      def prime(phrase)
        return nil unless @voice
        @fallback_audio = @voice.synthesize(phrase)
      end

      private

      def voice
        raise ArgumentError, "no voice: say and chat need synthesize and respond" unless @voice
        @voice
      end

      def step(now, level)
        target = now + (level == :up ? AMP_STEP_DB : -AMP_STEP_DB)
        return 0 if target > 0
        return AMP_MIN_DB if target < AMP_MIN_DB
        target
      end

      def record(action, extras = {})
        @state[:last_action] = action.to_s
        extras.each { |k, v| @state[k] = v }
      end
    end
  end
end
