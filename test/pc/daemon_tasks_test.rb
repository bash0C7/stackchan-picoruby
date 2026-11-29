class DaemonTasksTest < Picotest::Test
  PASSES = 10

  def setup
    FakeClock.reset(0)
    @ble = FakeBleClient.new
    link = StackChan::Controller::Link.new(central: @ble, clock: -> { FakeClock.now }, log: ->(line) {})
    @daemon = StackChan::Controller::Daemon.new(link: link, central: @ble, log: ->(line) {})
    @tasks = []
  end

  def teardown
    i = 0
    while i < @tasks.size
      @tasks[i].terminate
      i += 1
    end
  end

  def pass_tasks
    i = 0
    while i < PASSES
      Task.pass
      i += 1
    end
  end

  def test_the_tick_task_keeps_ticking_past_its_first_tick
    tick = @daemon.__send__(:start_tick)
    @tasks << tick
    pass_tasks
    assert_false tick.value.is_a?(NoMethodError)
    assert_true FakeClock.sleeps.size >= 2
  end
end
