class FakeQueue
  def initialize
    @items = []
  end

  def push(v)
    @items << v
  end

  def pop(timeout_ms: nil)
    @items.shift
  end

  def size
    @items.size
  end
end

class BLE
  HCI_CON_HANDLE_INVALID  = 0xffff
  GATT_EVENT_NOTIFICATION = 0xA7
  HCI_EVENT_LE_META = 0x3E
  HCI_EVENT_DISCONNECTION_COMPLETE = 0x05
  GATT_EVENT_PAYLOAD_OFFSET = 8

  module Utils
    def self.little_endian_to_int16(str)
      return 0 unless str
      (str.getbyte(0) || 0) | ((str.getbyte(1) || 0) << 8)
    end
  end

  def gatt_event_int16(event_packet, offset)
    Utils.little_endian_to_int16(event_packet.byteslice(GATT_EVENT_PAYLOAD_OFFSET + offset, 2))
  end

  def gatt_event_value(event_packet)
    event_packet.byteslice(GATT_EVENT_PAYLOAD_OFFSET + 4, gatt_event_int16(event_packet, 2))
  end

  attr_reader :role, :services, :state, :event_popped_count, :connect_calls, :writes

  def initialize(role, profile_data = nil)
    @role = role
    @event_queue = FakeQueue.new
    @pending = []
    @event_popped_count = 0
    @conn_handle = HCI_CON_HANDLE_INVALID
    @services = []
    @state = :TC_OFF
    @connect_calls = []
    @writes = []
  end

  def push_pending(packet)
    @pending << packet
  end

  def scan(timeout_ms: nil, stop_state: :TC_IDLE)
  end

  def packet_callback(event_packet)
  end

  def connect(adv_report)
    @connect_calls << adv_report
    true
  end

  def write_value_of_characteristic_without_response(conn_handle, handle, value)
    @writes << [:write, conn_handle, handle, value]
    0
  end

  def write_characteristic_descriptor_using_descriptor_handle(conn_handle, handle, value)
    @writes << [:descriptor, conn_handle, handle, value]
    0
  end

  private

  def _event_popped
    @event_popped_count += 1
    pkt = @pending.shift
    @event_queue.push(pkt) if pkt
  end
end

class FakeDaemonProxy
  def status
    { ble_connected: true }
  end
end

module FakeClock
  @now = 0
  @sleeps = []
  def self.now = @now
  def self.sleeps = @sleeps
  def self.reset(now)
    @now = now
    @sleeps = []
  end
  def self.sleep(ms)
    @sleeps << ms
    @now += ms
  end
end

module Machine
  def self.board_millis = FakeClock.now
end

def sleep_ms(ms)
  FakeClock.sleep(ms)
end

module DRb
  def self.create_socket(uri)
    nil
  end
end

unless Object.const_defined?(:Task)
  class Task
    attr_reader :name

    def initialize(name: nil, &block)
      @name = name
      @block = block
    end

    def terminate
    end
  end
end

unless Object.const_defined?(:FoundationModel)
  module FoundationModel
    class UnavailableError < RuntimeError; end
    class GenerationError < RuntimeError; end
    class TimeoutError < GenerationError; end

    class Session
      @reply = "やあ"
      @error = nil
      @unavailable = nil
      @prompts = []
      @instructions = []
      @choice = { "say" => "やあ", "face" => "joy", "look" => "person" }
      @fields = []

      def self.reset
        @reply = "やあ"
        @error = nil
        @unavailable = nil
        @prompts = []
        @instructions = []
        @choice = { "say" => "やあ", "face" => "joy", "look" => "person" }
        @fields = []
      end

      def self.choice=(value)
        @choice = value
      end

      def self.choice
        @choice
      end

      def self.fields
        @fields
      end

      def self.reply=(value)
        @reply = value
      end

      def self.error=(value)
        @error = value
      end

      def self.unavailable=(value)
        @unavailable = value
      end

      def self.reply
        @reply
      end

      def self.error
        @error
      end

      def self.unavailable
        @unavailable
      end

      def self.prompts
        @prompts
      end

      def self.instructions
        @instructions
      end

      def initialize(instructions:)
        raise Session.unavailable if Session.unavailable
        Session.instructions << instructions
      end

      def respond(prompt, timeout_ms: nil)
        Session.prompts << [prompt, timeout_ms]
        raise Session.error if Session.error
        Session.reply
      end

      def choose(prompt, fields, timeout_ms: nil)
        Session.prompts << [prompt, timeout_ms]
        Session.fields << fields
        raise Session.error if Session.error
        Session.choice
      end
    end
  end
end

unless Object.const_defined?(:Vision)
  module Vision
    module Camera
      @faces = []
      @text = ""
      @calls = []

      def self.reset
        @faces = []
        @text = ""
        @calls = []
      end

      def self.faces=(value)
        @faces = value
      end

      def self.text=(value)
        @text = value
      end

      def self.calls
        @calls
      end

      def self.start(position: :front, interval_ms: 500, text_interval_ms: 2000)
        @calls << :start
      end

      def self.stop
        @calls << :stop
      end

      def self.snapshot
        { state: "running", faces: @faces, text: @text, seq: 0 }
      end
    end
  end
end
