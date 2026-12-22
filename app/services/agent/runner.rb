module Agent
  class Runner
    # Setting up a course by chat reads context, then creates the course, its commitments and its
    # lists, often with a correction along the way.
    ROUNDS = 8
    # Multi-course onboarding dumps can create several courses, commitments, lists and today's plan.
    ONBOARDING_ROUNDS = 10
    # A check-in can read planning context, apply a plan, and save a summary.
    CHECK_IN_ROUNDS = 7
    # Reasoning models (GLM, DeepSeek Pro, ...) count their thinking as output.
    OUTPUT_TOKENS = 16_000
    # Input across every round of one reply, each of which resends the conversation.
    REQUEST_TOKENS = 200_000
    WALL_SECONDS = 120
    STREAM_INTERVAL = 0.25
    HISTORY_TURNS = 6
    # Earlier messages, newest first, share this many characters. A pasted syllabus fits whole.
    HISTORY_CHARACTERS = 20_000
    HISTORY_CUT = " [cut: the rest of this message isn't shown to you]"
    # JSON and prose run at three or more bytes per token, so this errs towards too many.
    BYTES_PER_TOKEN = 3

    class Limit < StandardError; end
    class Deadline < Limit; end
    class ModelChanged < StandardError; end

    # The provider chat of the last run, for usage and cost reporting.
    attr_reader :chat

    def initialize(turn)
      @turn = turn
      @reply = +""
      @input_used = 0
      @output_used = 0
      @usage_input = 0
      @usage_output = 0
      @usage_cache_read = 0
      @usage_cache_write = 0
      @usage_recorded = false
      @last_publish = 0
    end

    def call
      return unless update(:running)

      @claimed = true
      @deadline = monotonic + WALL_SECONDS
      @chat = build_chat
      run_rounds(@chat)
      finish(:completed)
    rescue ModelChanged
      finish(:failed, "The model changed while this message was queued. Send it again.")
    rescue Provider::Unavailable
      finish(:failed, "Set up the selected provider, model, and API key in AI settings.")
    rescue Limit => error
      finish(:failed, error.is_a?(Deadline) ? "The reply reached its time limit." : error.message)
    rescue RubyLLM::Error, Faraday::Error
      finish(:failed, "The provider could not finish the reply. Check AI settings and try again.")
    ensure
      # A duplicate delivery cannot claim a running or finished turn.
      finish(:failed, "The reply was interrupted.") if @claimed && @turn.running?
    end

    private
      def build_chat
        owner = @turn.user
        unless [ @turn.provider, @turn.model ] == [ owner.ai_provider, owner.model_for_agent_turn(@turn.view_context) ]
          raise ModelChanged
        end

        chat = Provider.chat(provider: @turn.provider, model: @turn.model, key: owner.ai_api_key)
        check_in = check_in?
        instructions = prompt("study_partner")
        instructions += "\n\n#{prompt("check_in")}" if check_in
        instructions += "\n\n#{prompt("replan")}" if replan?
        instructions += "\n\n#{prompt("onboarding")}" if onboarding?
        chat.with_instructions(instructions)
        tool_calls_per_round = onboarding? ? 12 : 6
        chat.with_tools(*Tools.new(@turn) { remaining_time }.adapters).with_tool_options(calls: tool_calls_per_round, concurrency: false)
        chat.before_request do |payload|
          @reserved_input = payload.to_json.bytesize / BYTES_PER_TOKEN + 256
          raise Limit, "The reply reached its token limit." if @input_used + @reserved_input > REQUEST_TOKENS
        end
        history.each do |message, reply|
          chat.add_message(role: :user, content: message)
          chat.add_message(role: :assistant, content: reply)
        end
        content = if check_in
          "Check-in data (JSON):\n#{ViewContext.new(owner).check_in(date: check_in_date(owner),
            tomorrow_revision: @turn.view_context["tomorrow_revision"]).to_json}"
        elsif replan?
          "Re-plan data (JSON):\n#{ViewContext.new(owner).replan(**@turn.view_context.symbolize_keys
            .slice(:time_left, :reasons, :note)).to_json}"
        elsif onboarding?
          "Onboarding data (JSON):\n#{ViewContext.new(owner).onboarding.to_json}"
        else
          view_context = ViewContext.new(owner)
          context = view_context.resolve(**@turn.view_context.symbolize_keys.slice(:view, :entity_id))
          if (plan_date = @turn.check_in_plan_date)
            context[:check_in_follow_up] = { plan_date:, still_tomorrow: plan_date == view_context.today + 1 }
          end
          "Current StudyTrack view data (JSON):\n#{context.to_json}"
        end
        external_context = ExternalContext.prompt_section unless onboarding?
        message = [ content, external_context, "Owner message:\n#{@turn.message}" ].compact.join("\n\n")
        chat.add_message(role: :user, content: message)
        chat
      end

      def check_in?
        @turn.view_context["mode"] == "check_in"
      end

      def replan?
        @turn.view_context["mode"] == "replan"
      end

      def onboarding?
        @turn.view_context["mode"] == "onboarding"
      end

      def check_in_date(owner)
        date = @turn.view_context["check_in_date"]
        date ? Date.iso8601(date) : StudyDay.new(owner).date_at(@turn.created_at)
      end

      def prompt(name)
        Rails.root.join("app/agent/prompts/#{name}.txt").read
      end

      # Earlier [message, reply] pairs, oldest first. What no longer fits is cut from the oldest and says so.
      def history
        left = HISTORY_CHARACTERS
        turns = @turn.agent_conversation.agent_turns.completed.where(id: ...@turn.id)
          .where.not(reply: "").order(id: :desc).limit(HISTORY_TURNS)
        turns.filter_map { |turn|
          next if left < HISTORY_CUT.length * 4

          reply = turn.reply.truncate(left / 2, omission: HISTORY_CUT)
          message = turn.message.truncate(left - reply.length, omission: HISTORY_CUT)
          left -= reply.length + message.length
          [ message, reply ]
        }.reverse
      end

      def run_rounds(chat)
        rounds = if check_in? then CHECK_IN_ROUNDS
        elsif onboarding? then ONBOARDING_ROUNDS
        else ROUNDS
        end
        rounds.times do |round|
          budget = OUTPUT_TOKENS - @output_used
          raise Limit, "The reply reached its token limit." unless budget.positive?

          chat.with_max_output_tokens(budget)
          round_bytes = @reply.bytesize
          @separator_pending = round_bytes.positive?
          response = Timeout.timeout(remaining_time, Deadline) do
            chat.generate { |chunk| stream(chunk.content) }
          end
          append(response.content.to_s) if round_bytes == @reply.bytesize
          usage = response.tokens
          if usage
            @usage_input += usage.input.to_i
            @usage_output += usage.output.to_i
            @usage_cache_read += usage.cache_read.to_i
            @usage_cache_write += usage.cache_write.to_i
          end
          @input_used += usage.input ? usage.input + usage.cache_read.to_i + usage.cache_write.to_i : @reserved_input
          @output_used += usage.output || budget
          if @input_used > REQUEST_TOKENS || @output_used > OUTPUT_TOKENS || response.finish_reason == :max_tokens
            raise Limit, "The reply reached its token limit."
          end
          remaining_time
          unless response.tool_call?
            # Keep only the final answer, not the model's narration between tool rounds. The changes
            # it made appear under the reply.
            final = @reply.byteslice(round_bytes..).to_s.strip
            @reply = final if round.positive? && final.present?
            return
          end

          if round == rounds - 1
            raise Limit, "StudyTrack ran out of steps before finishing. Changes shown here were saved; ask it to continue."
          end

          events = Event.where(agent_turn_id: @turn.id)
          previous = events.maximum(:id) || 0
          chat.run_tools
          owner = @turn.user
          if events.where(id: (previous + 1)..).exists?
            # Show the changes so far under the reply while the next round runs.
            Thread.handle_interrupt(Deadline => :never) { ChatHistory.broadcast_turn(@turn) }
            Turbo::StreamsChannel.broadcast_refresh_to(owner, :today)
            Turbo::StreamsChannel.broadcast_refresh_to(owner, :onboarding)
          end
          remaining_time
        end
      end

      def stream(text)
        return unless text.is_a?(String) && !text.empty?

        append(text)
        Thread.handle_interrupt(Deadline => :never) { publish } if monotonic - @last_publish >= STREAM_INTERVAL
      end

      def append(text)
        return if text.empty?

        @reply << "\n\n" if @separator_pending
        @separator_pending = false
        @reply << text
      end

      def publish
        raise Limit, "The reply is no longer active." unless update(:running, reply: @reply.dup)

        @last_publish = monotonic
        ChatHistory.broadcast_turn(@turn)
      end

      def remaining_time
        remaining = @deadline - monotonic
        raise Deadline unless remaining.positive?

        remaining
      end

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def update(status, **attributes)
        Ops::UpdateAgentTurn.call(actor: "owner", turn: @turn, status:, **attributes)
      end

      def finish(status, failure = nil)
        return unless @claimed

        record_usage
        if update(status, reply: @reply.dup, failure:)
          ChatHistory.broadcast_turn(@turn)
          # Today's check-in card shows whether the review finished; onboarding updates its progress strip.
          Turbo::StreamsChannel.broadcast_refresh_to(@turn.user, :today) if check_in?
          Turbo::StreamsChannel.broadcast_refresh_to(@turn.user, :onboarding) if onboarding?
        end
      end

      def usage_kind
        if check_in? then "check_in"
        elsif replan? then "replan"
        elsif onboarding? then "onboarding"
        else "chat"
        end
      end

      def record_usage
        return if @usage_recorded

        @usage_recorded = true
        AiUsage.record!(
          provider: @turn.provider,
          model: @turn.model,
          kind: usage_kind,
          input_tokens: @usage_input,
          output_tokens: @usage_output,
          cache_read_tokens: @usage_cache_read,
          cache_write_tokens: @usage_cache_write
        )
      end
  end
end
