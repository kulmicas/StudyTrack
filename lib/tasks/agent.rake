namespace :agent do
  desc "Run a tiny OpenRouter coursework tool and streaming smoke test"
  task smoke: :environment do
    key = ENV["OPENROUTER_API_KEY"]
    abort "OPENROUTER_API_KEY is missing." if key.blank?

    # Exercise a real command without loading or modifying an owner's records.
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/schema.rb") }
    owner = User.create!(id: 1, timezone: "Etc/UTC", password: SecureRandom.hex(16))
    course = Ops::UpsertCourse.call(actor: "owner", name: "Smoke course", color: "#638278")
    turn = AgentConversation.create!(user: owner).agent_turns.create!(status: :running, started_at: Time.current,
      message: "Coursework smoke test", provider: "openrouter", model: "deepseek/deepseek-v4.1-flash-1214")
    tool = Agent::Tools.new(turn) { }.adapters.find { |adapter| adapter.name == "upsert_list" }
    chat = Agent::Provider.chat(provider: turn.provider, model: turn.model, key: key)
    chat.with_tools(tool).with_tool_options(choice: :required, calls: 1).with_max_output_tokens(128)
    chat.add_message(role: :user, content: "Use upsert_list for course #{course.id}. Name the list Practice and add one item labeled Exercise. Then reply with Practice only.")

    begin
      received = false
      Timeout.timeout(30) do
        response = chat.generate { |_| }
        abort "Smoke did not receive the coursework tool call." unless response.tool_calls.map(&:name) == [ "upsert_list" ]
        chat.run_tools
        saved = course.lists.find_by(name: "Practice")
        abort "The coursework tool did not save the expected item." unless saved&.items&.exists?(label: "Exercise")

        chat.with_tool_options(choice: :none).with_max_output_tokens(24)
        response = chat.generate { |chunk| received ||= chunk.content.present? }
        abort "Smoke did not stream the expected reply." unless received && response.content.to_s.downcase.include?("practice")
      end
    rescue RubyLLM::Error, Faraday::Error, Timeout::Error
      abort "OpenRouter smoke request failed."
    ensure
      cost = chat.cost.total if chat.usage_entries.any?
      puts(cost ? format("OpenRouter cost USD %.8f", cost) : "OpenRouter cost unavailable.")
    end
  rescue Agent::Provider::Unavailable
    abort "OpenRouter could not initialize the smoke request."
  end
end

namespace :agent do
  desc "Run one live nightly check-in against OpenRouter on a throwaway in-memory database"
  task checkin_smoke: :environment do
    key = ENV["OPENROUTER_API_KEY"]
    abort "OPENROUTER_API_KEY is missing." if key.blank?

    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/schema.rb") }
    owner = User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 4, password: SecureRandom.hex(16),
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4.1-flash-1214", ai_api_key: key)
    today = StudyDay.new(owner).date_at
    math = Ops::UpsertCourse.call(actor: "owner", name: "Linear Algebra", color: "#5b6fd6")
    econ = Ops::UpsertCourse.call(actor: "owner", name: "Macroeconomics", color: "#e0803c")
    list = Ops::UpsertList.call(actor: "owner", course_id: econ.id, name: "Textbook", display: "grid",
      items: [ { label: "7.3", planned_on: today }, { label: "7.4", planned_on: today }, { label: "7.5" }, { label: "7.6" } ])
    Ops::SetDayPlan.call(actor: "owner", study_date: today, entries: [
      { course_id: math.id, minutes: 60, nudge: "Eigenvalue problem set" }, { course_id: econ.id, minutes: 60, nudge: "7.3–7.4" }
    ])
    started = [ StudyDay.new(owner).boundary(today), Time.current - 2.hours ].max
    StudySession.create!(course: math, started_at: started, ended_at: started + 55.minutes, source: "manual")
    StudySession.create!(course: econ, started_at: started + 60.minutes, ended_at: started + 85.minutes, source: "manual")
    Ops::SaveCheckIn.call(actor: "owner", study_date: today, my_rating: 6, obstacles: [ "low_energy" ], tomorrow_load: "light",
      my_words: "Did the eigenvalue set. Finished 7.3 but ran out of steam on 7.4.")
    turn = AgentConversation.create!(user: owner).agent_turns.create!(message: "Check-in · 6/10 · plan too much · light day tomorrow\n\nDid the eigenvalue set. Finished 7.3 but ran out of steam on 7.4.",
      view_context: { view: "today", mode: "check_in" }, provider: owner.ai_provider, model: owner.ai_model)

    runner = Agent::Runner.new(turn)
    runner.call
    turn.reload
    check_in = CheckIn.sole
    tomorrow = Allocation.where(study_date: today + 1).includes(:course).order(:id)
    puts "Turn: #{turn.status}#{" (#{turn.failure})" if turn.failure}"
    puts "Verdict: #{check_in.verdict.inspect} · agent rating #{check_in.agent_rating.inspect}"
    puts "Tomorrow: #{tomorrow.map { |row| "#{row.course.name} #{row.minutes} min (#{row.nudge})" }.join("; ")}"
    puts "7.3 done: #{list.items.find_by!(label: "7.3").done_on.inspect} · planned tomorrow: #{list.items.where(planned_on: today + 1).pluck(:label).inspect}"
    puts "Agent changes: #{Event.by_agent.count}"
    puts "Reply:\n#{turn.reply}"
    cost = runner.chat&.cost&.total if runner.chat&.usage_entries&.any?
    puts(cost ? format("OpenRouter cost USD %.6f", cost) : "OpenRouter cost unavailable.")
    abort "Check-in smoke failed." unless turn.completed? && check_in.reviewed? && tomorrow.any?
  end
end
