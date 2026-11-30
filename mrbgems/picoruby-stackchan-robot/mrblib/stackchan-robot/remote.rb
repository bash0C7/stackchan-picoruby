module StackChan
  class Robot
    class Remote
      BUILT_INS = [:command, :servo, :led, :face, :text, :torque, :read_pos, :stack_free,
                   :selftest, :touches, :audio_begin, :audio_chunk, :audio_play, :audio_done,
                   :servo_health, :amp_volume, :memory]

      TOUCH_QUEUE_CAP = 16

      class Lines < Array
        def write(s)
          push(s)
        end
      end

      attr_reader :exposed

      def initialize(dispatcher, remote_handlers: {}, speaker: nil, head: nil)
        @dispatcher   = dispatcher
        @exposed      = BUILT_INS + remote_handlers.keys
        @speaker      = speaker
        @head         = head
        @touch_queue  = []
        @audio_buf    = String.new
        @audio_text   = nil
        @audio_pending = false
        @player       = nil
        names = remote_handlers.keys
        i = 0
        while i < names.size
          define_handler(names[i], remote_handlers[names[i]])
          i += 1
        end
      end

      def command(frame)
        pairs = {}
        keys = frame.keys
        i = 0
        while i < keys.size
          pairs[keys[i].to_s] = frame[keys[i]].to_s
          i += 1
        end
        lines = Lines.new
        @dispatcher.handle_to(pairs, lines)
        lines
      end
      alias servo command
      alias led command

      def face(id)
        command({ "F" => id })
      end

      def text(s)
        command({ "text" => s })
      end

      def torque(on)
        command({ "torque" => (on == true || on.to_s == "on") ? "on" : "off" })
      end

      def read_pos
        command({ "read" => "pos" })
      end

      def stack_free
        free = Machine.respond_to?(:stack_high_water_mark) ? Machine.stack_high_water_mark : "unknown"
        lines = Lines.new
        lines.write("<stack_free:#{free}>\n")
        lines
      end

      def memory(gc = nil)
        GC.start if gc
        stats = Object.const_defined?(:PicoRubyVM) ? PicoRubyVM.memory_statistics : {}
        keys = stats.keys
        pairs = []
        counts = ObjectSpace.count_objects
        names = [:TOTAL, :FREE, :T_STRING, :T_ARRAY, :T_HASH, :T_OBJECT, :T_DATA, :T_PROC, :T_ENV]
        n = 0
        while n < names.size
          pairs << "#{names[n]}:#{counts[names[n]]}" if counts.key?(names[n])
          n += 1
        end
        i = 0
        while i < keys.size
          pairs << "#{keys[i]}:#{stats[keys[i]]}"
          i += 1
        end
        lines = Lines.new
        lines.write("<memory:#{pairs.join(',')}>\n")
        lines
      end

      def selftest
        command({ "selftest" => "run" })
      end

      def push_touch(zone)
        @touch_queue.push(zone)
        @touch_queue.shift while @touch_queue.size > TOUCH_QUEUE_CAP
      end

      def touches
        zones = @touch_queue
        @touch_queue = []
        zones
      end

      def audio_begin(n)
        @audio_buf = String.new
        @audio_text = nil
        @audio_pending = false
        true
      end

      def audio_chunk(bytes)
        @audio_buf << bytes
        @audio_buf.bytesize
      end

      def audio_play(text = nil)
        @audio_text = text
        @audio_pending = true
        true
      end

      def audio_done
        !@audio_pending && !playing?
      end

      def amp_volume(db = nil)
        speaker = @speaker
        return nil unless speaker
        speaker.volume_db = db unless db.nil?
        speaker.volume_db
      end

      def servo_health
        lines = Lines.new
        if @head.nil?
          lines.write("?\n")
          return lines
        end
        health = @head.read_health
        yaw_err, yaw_status = health[:yaw]
        pitch_err, pitch_status = health[:pitch]
        lines.write("<yaw_err:#{err_label(yaw_err)},yaw_status:#{status_label(yaw_status)}," \
                    "pitch_err:#{err_label(pitch_err)},pitch_status:#{status_label(pitch_status)}>\n")
        lines
      end

      def perform_audio_play
        player = @player
        if player && player.status == :DORMANT
          player.close
          @player = nil
        end
        if @audio_pending && !playing?
          @audio_pending = false
          clip = @audio_buf
          shown = @audio_text
          @audio_text = nil
          speaker = @speaker
          text(shown) if shown
          @player = Task.new { speaker.play_ulaw(clip) } if speaker && clip.bytesize > 0
        end
        playing?
      end

      private

      def playing?
        player = @player
        !player.nil? && player.status != :DORMANT
      end

      def define_handler(name, handler)
        return if respond_to?(name, true)
        define_singleton_method(name) { |*args| handler.call(@dispatcher.robot_handle, *args) }
      end

      def err_label(err)
        err.nil? ? "none" : err.to_s
      end

      def status_label(status)
        status.nil? ? "unknown" : status.to_s
      end
    end
  end
end
