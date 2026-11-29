class MindTest < Picotest::Test
  class Capture
    attr_reader :out

    def initialize
      @out = ""
    end

    def write(s)
      @out += s
      s.bytesize
    end
  end

  class RecordingSession
    attr_reader :calls

    def initialize(reply: "やあ")
      @reply = reply
      @calls = []
    end

    def respond(prompt, timeout_ms:)
      @calls << [prompt, timeout_ms]
      @reply
    end
  end

  def setup
    FoundationModel::Session.reset
  end

  def mind_with(session)
    StackChan::Controller::Mind.new(timeout_ms: 5_000, session: session)
  end

  def respond_capturing(mind, prompt)
    saved = $stderr
    capture = Capture.new
    $stderr = capture
    begin
      reply = mind.respond(prompt, {})
    ensure
      $stderr = saved
    end
    [reply, capture.out]
  end

  def test_situation_lists_the_known_keys_in_order
    ctx = { last_face: "joy", last_say: "やあ", last_heard: "おはよう", last_action: "say" }
    want = "今の状況:\n- 今の表情: joy\n- 自分が直前に言ったこと: 「やあ」\n- 直前に相手から聞いた話: 「おはよう」"
    assert_equal want, StackChan::Controller::Mind.situation(ctx)
  end

  def test_situation_is_empty_without_known_keys_or_a_hash
    assert_equal "", StackChan::Controller::Mind.situation({ last_action: "chat" })
    assert_equal "", StackChan::Controller::Mind.situation(nil)
  end

  def test_a_bare_prompt_goes_to_the_session_with_the_timeout
    session = RecordingSession.new(reply: "こんにちは！")
    assert_equal "こんにちは！", mind_with(session).respond("こんにちは")
    assert_equal [["こんにちは", 5_000]], session.calls
  end

  def test_the_context_becomes_a_situation_above_the_question
    session = RecordingSession.new
    mind_with(session).respond("元気？", { last_face: "joy", last_heard: "おはよう" })
    want = "今の状況:\n- 今の表情: joy\n- 直前に相手から聞いた話: 「おはよう」\n\n問いかけ: 元気？"
    assert_equal want, session.calls[0][0]
  end

  def test_a_context_without_known_keys_leaves_the_prompt_bare
    session = RecordingSession.new
    mind_with(session).respond("元気？", { last_action: "chat" })
    assert_equal "元気？", session.calls[0][0]
  end

  def test_building_a_mind_does_not_create_a_session
    StackChan::Controller::Mind.new(timeout_ms: 10_000)
    assert_equal [], FoundationModel::Session.instructions
  end

  def test_the_session_is_created_on_the_first_respond_with_the_persona_and_kept
    FoundationModel::Session.reply = "はーい"
    mind = StackChan::Controller::Mind.new(timeout_ms: 10_000)
    assert_equal "はーい", mind.respond("やあ")
    assert_equal "はーい", mind.respond("もう一度")
    assert_equal [StackChan::Controller::Mind::PERSONA], FoundationModel::Session.instructions
    assert_equal [["やあ", 10_000], ["もう一度", 10_000]], FoundationModel::Session.prompts
  end

  def test_a_mind_with_a_body_also_chooses_a_face_and_a_look
    FoundationModel::Session.choice = { "say" => "こんにちは", "face" => "joy", "look" => "left" }
    mind = StackChan::Controller::Mind.new(timeout_ms: 10_000, body: true)
    assert_equal "こんにちは", mind.respond("やあ")
    assert_equal({ "say" => "こんにちは", "face" => "joy", "look" => "left" }, mind.last_choice)
    mind_class = StackChan::Controller::Mind
    assert_equal [mind_class::PERSONA + mind_class::BODY_NOTE], FoundationModel::Session.instructions
    assert_equal [{ "say" => mind_class::SAY_FIELD, "face" => mind_class::FACES, "look" => mind_class::LOOKS }],
                 FoundationModel::Session.fields
    assert_equal [["やあ", 10_000]], FoundationModel::Session.prompts
  end

  def test_an_empty_say_is_no_reply_and_a_failure_forgets_the_last_choice
    mind = StackChan::Controller::Mind.new(body: true)
    FoundationModel::Session.choice = { "say" => "", "face" => "sad", "look" => "front" }
    assert_nil mind.respond("やあ")
    FoundationModel::Session.error = FoundationModel::GenerationError.new("guardrail")
    reply, _err = respond_capturing(mind, "やあ")
    assert_nil reply
    assert_nil mind.last_choice
  end

  def test_a_mind_without_a_body_keeps_no_choice
    mind = StackChan::Controller::Mind.new
    assert_equal "やあ", mind.respond("やあ")
    assert_nil mind.last_choice
    assert_equal [], FoundationModel::Session.fields
  end

  def test_a_failed_generation_answers_nil_and_writes_the_error_to_stderr
    [FoundationModel::GenerationError.new("guardrail"), FoundationModel::TimeoutError.new("no reply")].each do |error|
      FoundationModel::Session.error = error
      reply, err = respond_capturing(StackChan::Controller::Mind.new, "やあ")
      assert_nil reply
      assert_equal "[mind] respond error: #{error.class}: #{error.message}\n", err
    end
  end

  def test_correct_asks_a_fresh_session_with_the_correction_instructions_each_time
    FoundationModel::Session.reply = "リハーサル後"
    mind = StackChan::Controller::Mind.new(timeout_ms: 10_000, correct_timeout_ms: 4_000)
    assert_equal "リハーサル後", mind.correct("7ハーサル後")
    mind.correct("昼食")
    want = StackChan::Controller::Mind::CORRECT_INSTRUCTIONS
    assert_equal [want, want], FoundationModel::Session.instructions
    assert_equal [["7ハーサル後", 4_000], ["昼食", 4_000]], FoundationModel::Session.prompts
  end

  def test_a_failed_correction_answers_nil_and_writes_the_error_to_stderr
    FoundationModel::Session.error = FoundationModel::TimeoutError.new("no reply")
    saved = $stderr
    capture = Capture.new
    $stderr = capture
    begin
      assert_nil StackChan::Controller::Mind.new.correct("7ハーサル")
    ensure
      $stderr = saved
    end
    assert_equal "[mind] correct error: FoundationModel::TimeoutError: no reply\n", capture.out
  end

  def test_an_unavailable_session_answers_nil_and_is_not_kept
    FoundationModel::Session.unavailable = FoundationModel::UnavailableError.new("Apple Intelligence is off")
    mind = StackChan::Controller::Mind.new
    reply, err = respond_capturing(mind, "やあ")
    assert_nil reply
    assert_equal "[mind] respond error: FoundationModel::UnavailableError: Apple Intelligence is off\n", err
    assert_equal [], FoundationModel::Session.instructions
    FoundationModel::Session.unavailable = nil
    assert_equal "やあ", mind.respond("やあ")
    assert_equal [StackChan::Controller::Mind::PERSONA], FoundationModel::Session.instructions
  end
end
