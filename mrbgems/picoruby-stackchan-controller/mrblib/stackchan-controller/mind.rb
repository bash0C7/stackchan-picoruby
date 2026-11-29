module StackChan
  class Controller
    class Mind
      PERSONA = "あなたは小さな卓上ロボットの『スタックチャン』です。" \
                "頭を撫でられたり、話しかけられたりしたら、その状況にあわせて" \
                "日本語で1〜2文の短い返事をしてください。19文字以内に収まる長さで。" \
                "ただの相槌や『はい』で済ませず、相手や場の状況に触れた具体的な返事をしてください。"

      def self.situation(ctx)
        return "" unless ctx.is_a?(Hash)
        parts = []
        parts << "今の表情: #{ctx[:last_face]}"               if ctx[:last_face]
        parts << "自分が直前に言ったこと: 「#{ctx[:last_say]}」"   if ctx[:last_say]
        parts << "直前に相手から聞いた話: 「#{ctx[:last_heard]}」" if ctx[:last_heard]
        parts.empty? ? "" : "今の状況:\n- " + parts.join("\n- ")
      end

      CORRECT_INSTRUCTIONS = "あなたはカメラの文字認識（OCR）の読み取り結果を直す係です。" \
                             "読み間違いや欠けた文字を推測して自然な日本語に直し、直した文だけを1行で返してください。" \
                             "説明や前置き、かぎかっこは付けないでください。"

      def initialize(timeout_ms: 60_000, correct_timeout_ms: 5_000, session: nil)
        @timeout_ms         = timeout_ms
        @correct_timeout_ms = correct_timeout_ms
        @session            = session
      end

      def correct(text)
        FoundationModel::Session.new(instructions: CORRECT_INSTRUCTIONS).respond(text, timeout_ms: @correct_timeout_ms)
      rescue FoundationModel::UnavailableError, FoundationModel::GenerationError => e
        $stderr.write("[mind] correct error: #{e.class}: #{e.message}\n")
        nil
      end

      def respond(prompt, ctx = {})
        situation = Mind.situation(ctx)
        full = situation.empty? ? prompt : "#{situation}\n\n問いかけ: #{prompt}"
        session.respond(full, timeout_ms: @timeout_ms)
      rescue FoundationModel::UnavailableError, FoundationModel::GenerationError => e
        $stderr.write("[mind] respond error: #{e.class}: #{e.message}\n")
        nil
      end

      private

      def session
        @session ||= FoundationModel::Session.new(instructions: PERSONA)
      end
    end
  end
end
