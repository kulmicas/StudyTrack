# Seeds the throwaway ui_check database.
# Usage: bin/rails runner script/ui/seed.rb <state> [turn_id]
abort "ui seed refuses to touch #{ActiveRecord::Base.connection_db_config.database}" unless
  ActiveRecord::Base.connection_db_config.database.to_s.end_with?("ui_check.sqlite3")

require Rails.root.join("db/demo_data")

def current_day
  StudyDay.new(User.sole).date_at
end

# The assistant counts as on with any supported model and a key; ui_check never runs the job.
def assistant(on)
  User.sole.update!(ai_provider: on ? "openrouter" : nil, ai_model: on ? "deepseek/deepseek-v4-flash" : nil,
    ai_api_key: on ? "ui-check-key" : nil)
end

def seed_check_in_pending
  assistant(true)
  today = current_day
  Ops::SaveCheckIn.call(actor: "owner", study_date: today, my_rating: 3, tomorrow_load: "medium",
    my_words: "Got the tutorial done but stalled on the textbook. Tired by eight.")
  conversation = User.sole.agent_conversations.find_or_create_by!(context_key: "check_in:#{today.iso8601}") do |c|
    c.kind = "check_in"
    c.title = "Check-in · #{today.strftime("%a %-d %b")}"
  end
  conversation.agent_turns.create!(status: :queued,
    message: "Check-in · #{today.iso8601} · 3/5 · medium day tomorrow",
    view_context: { view: "today", mode: "check_in", check_in_date: today.iso8601 },
    provider: "openrouter", model: "deepseek/deepseek-v4-flash")
end

def seed_check_in
  assistant(true)
  owner = User.sole
  today = current_day
  focus = CheckIn.focus_deadlines(StudyDay.new(owner), date: today).first
  Ops::SaveCheckIn.call(actor: "owner", study_date: today, my_rating: 4, tomorrow_load: "light",
    obstacles: %w[harder_than_expected low_energy],
    tomorrow_focus: ("commitment:#{focus.id}" if focus),
    my_words: "The tutorial took longer than expected.", notes_for_tomorrow: "Keep time for the textbook.")
  conversation = owner.agent_conversations.find_or_create_by!(context_key: "check_in:#{today.iso8601}") do |c|
    c.kind = "check_in"
    c.title = "Check-in · #{today.strftime("%a %-d %b")}"
  end
  turn = conversation.agent_turns.create!(status: :completed, message: "Check-in · 4/5 · light day tomorrow",
    reply: "The tutorial took longer than planned, and that’s the second day the textbook slipped.\n\n" \
      "Tomorrow is lighter, as you asked: most of the time goes to the textbook, with a short set of problems. " \
      "If the textbook stalls again, tell me and I’ll split it smaller.",
    view_context: { view: "today", mode: "check_in", check_in_date: today.iso8601 },
    provider: "openrouter", model: "deepseek/deepseek-v4-flash")
  Current.set(agent_turn: turn) do
    entries = Course.active.order(:id).first(2).zip([ 40, 25 ]).map { |course, minutes| { course_id: course.id, minutes: } }
    Ops::ReplanDay.call(actor: turn.actor, study_date: today + 1, entries:, decision: "agree",
      operation_id: "ui-tomorrow", expected_revision: 0)
    Ops::SaveCheckIn.call(actor: turn.actor, study_date: today,
      agent_summary_md: "The tutorial took longer than planned. Tomorrow leaves more room for the textbook.")
  end
  turn.agent_conversation.agent_turns.create!(status: :completed, message: "Can the problems get more of tomorrow?",
    reply: "Done: the problems get 30 of tomorrow’s minutes and the textbook keeps the rest. The total stays the same.",
    view_context: { view: "today", check_in_date: today.iso8601 }, provider: "openrouter", model: "deepseek/deepseek-v4-flash")
end

# The reply quotes the plan the re-plan saved, so the prose and the card agree on every course.
def replan_reply(result)
  rows = result.fetch("remaining").sort_by { |row| [ -row.fetch("after"), row.fetch("course_id") ] }
  total = rows.sum { |row| row.fetch("after") }
  minutes = rows.select { |row| row["after"].positive? }
    .map { |row| "#{row.fetch("course")} #{row.fetch("after")} min" }
  done = rows.select { |row| row["after"].zero? }.map { |row| row.fetch("course") }
  text = if minutes.any?
    "A shorter rest of today, #{total} min in all: #{minutes.to_sentence}."
  else
    "No study time remains in today’s plan."
  end
  text += " #{done.to_sentence} #{done.one? ? "gets" : "get"} no more time today." if done.any?
  "#{text} The minutes you’ve already recorded stay on the plan."
end

def seed_grouped_today
  today = current_day
  plan = DayPlan.for_date(today)
  list = List.find_by!(name: "Textbook sections")
  sections = list.items.order(:id).first(2)
  items = sections.map { |item| { label: item.label, position: item.position, group_label: "Chapter 2" } }
  Ops::UpsertList.call(actor: "owner", list_id: list.id, course_id: list.course_id, items:, merge_items: true)
  Ops::ReplanDay.call(actor: "owner", study_date: today, expected_revision: plan.revision,
    operation_id: "ui-grouped-today", entries: [], item_ids: plan.selection.fetch("item_ids") | sections.map(&:id))
end

# A finished "Re-plan today": the rest of today halved per course, as the assistant would write it.
def seed_replanned
  assistant(true)
  owner = User.sole
  today = current_day
  study_day = StudyDay.new(owner)
  activity = DayActivity.new(study_day:, date: today, now: Time.current)
  plan = DayPlan.for_date(today)
  entries = plan.allocations.includes(:course).map do |row|
    recorded = activity.minutes_for(row.course)
    left = [ row.minutes - recorded, 0 ].max
    { course_id: row.course_id, minutes: recorded + (left / 10 * 5) }
  end
  conversation = owner.agent_conversations.create!(kind: "replan", title: "Re-plan · #{today.strftime("%a %-d %b")}")
  turn = conversation.agent_turns.create!(status: :completed,
    message: "Re-plan the rest of today · about an hour left · Low energy\n\nLong lab, I’m tired.",
    view_context: { view: "today", mode: "replan", replan_date: today.iso8601, time_left: "About an hour", reasons: [ "Low energy" ],
      note: "Long lab, I’m tired.", today_revision: plan.revision },
    provider: "openrouter", model: "deepseek/deepseek-v4-flash")
  Current.set(agent_turn: turn) do
    result = Ops::ReplanDay.call(actor: turn.actor, study_date: today, entries:, decision: "agree",
      operation_id: "ui-replan-#{SecureRandom.hex(4)}", expected_revision: plan.revision)
    turn.update!(reply: replan_reply(result))
  end
end

def clear_replanned
  turns = AgentTurn.all.select { |turn| turn.view_context["mode"] == "replan" }.map(&:id)
  Event.by_agent.where(agent_turn_id: turns, entity_type: "DayPlan").each do |event|
    Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id) unless event.reversal
  end
  events = Event.where(agent_turn_id: turns).ids
  Event.where(reverts_event_id: events).delete_all
  Event.where(id: events).delete_all
  AgentTurn.where(id: turns).delete_all
  AgentConversation.where(kind: "replan").left_outer_joins(:agent_turns).where(agent_turns: { id: nil }).delete_all
end

def seed_onboarding_ready
  assistant(true)
  owner = User.sole
  today = current_day
  conversation = owner.agent_conversations.find_or_create_by!(context_key: "onboarding") do |c|
    c.kind = "onboarding"
    c.title = "Course setup"
  end
  courses = Course.active.order(:id).first(2)
  # A long paste, like a copied course page, collapses in the thread.
  paste = [ "Linear Algebra: weekly problem sets Fridays at 16:00, midterm in 10 days. Organic Chemistry: lab report due Wednesday.",
    "", "Linear Algebra deadlines:", *(1..12).map { |n| "- Problem set #{n}, due Friday of week #{n} at 16:00" },
    "", "Organic Chemistry:", "- Lab report 3, due Wednesday 23:59", "- Lab safety quiz before the first session" ].join("\n")
  turn_1 = conversation.agent_turns.create!(status: :completed,
    message: paste,
    reply: "Set up Linear Algebra and Organic Chemistry with their upcoming deadlines and problem sets.\n\n" \
      "Two quick optional questions:\n- Does either course have an attendance or exercise eligibility gate?\n- Which one matters more when time is tight?\n\n" \
      "Paste another course anytime, or ask me to build today’s plan.",
    view_context: { view: "courses", mode: "onboarding", onboarding_date: today.iso8601 },
    provider: "openrouter", model: "deepseek/deepseek-v4-flash")
  turn_2 = conversation.agent_turns.create!(status: :completed,
    message: "That's all my courses for now. Build a first plan for today.",
    reply: "Here’s your first plan for today: Linear Algebra gets the larger block before Friday’s set, plus a focused block on Organic Chemistry. Head to Today to start the timer.",
    view_context: { view: "courses", mode: "onboarding", onboarding_date: today.iso8601 },
    provider: "openrouter", model: "deepseek/deepseek-v4-flash")
  Current.set(agent_turn: turn_1) do
    linear, organic = courses
    [ [ linear, "Problem set 10", 8 ], [ linear, "Problem set 11", 15 ], [ organic, "Lab safety quiz", 2 ] ].each do |course, title, days|
      Ops::UpsertCommitment.call(actor: turn_1.actor, course_id: course.id, title:, due_on: today + days, kind: "submission")
    end
  end
  plan = DayPlan.for_date(today)
  Current.set(agent_turn: turn_2) do
    entries = courses.zip([ 75, 45 ]).map { |course, minutes| { course_id: course.id, minutes: } }
    Ops::ReplanDay.call(actor: turn_2.actor, study_date: today, entries:, decision: "agree",
      operation_id: "ui-onboarding-#{SecureRandom.hex(4)}", expected_revision: plan.revision)
  end
  turn_1
end

def clear_onboarding
  turns = AgentTurn.all.select(&:onboarding?).map(&:id)
  turns.reverse_each do |turn_id|
    Ops::UndoAgentTurn.call(actor: "owner", turn_id:)
  rescue Ops::Command::Rejected
    # Already undone in the browser.
  end
  events = Event.where(agent_turn_id: turns).ids
  Event.where(reverts_event_id: events).delete_all
  Event.where(id: events).delete_all
  AgentTurn.where(id: turns).delete_all
  AgentConversation.where(kind: "replan").left_outer_joins(:agent_turns).where(agent_turns: { id: nil }).delete_all
end

def restore_open_check_in
  clear_replanned
  clear_onboarding
  IntegrationToken.delete_all
  ExternalContextFeed.delete_all
  assistant(false)
  today = current_day
  turns = AgentTurn.all.select { |turn| turn.view_context["check_in_date"] }.map(&:id)
  check_in = CheckIn.for_date(today)
  return unless check_in
  plan = DayPlan.find_by(study_date: today + 1)
  Event.where(agent_turn_id: turns).delete_all
  Event.where(entity_type: "CheckIn", entity_id: check_in.id).delete_all
  check_in.destroy!
  AgentTurn.where(id: turns).delete_all
  plan&.destroy!
  Allocation.where(study_date: today + 1).delete_all
end

def seed_empty_owner
  [ AiUsage, StudyPreference, IntegrationToken, ExternalContextFeed, Event, CheckIn, AgentConfirmation, AgentTurn, AgentConversation, CommitmentEvidence,
    ProgressMark, Item, List, Commitment, StudySession, Allocation, DayPlan, Course, User ].each(&:delete_all)
  User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5,
    ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "ui-check-key")
end

case ARGV.first
when "integration_settings"
  Ops::CreateIntegrationToken.call(actor: "owner", name: "Course-import", scopes: [ "context:write" ])
  Ops::UpsertExternalContextFeed.call(actor: "client:Course-import", name: "upcoming-coursework",
    content: "Problem set 4 is due Friday. Review sections 2.3 and 2.4 before starting.", ttl_seconds: 86_400)
  exit
when "empty_owner"
  seed_empty_owner
  exit
when "checked_in"
  seed_check_in
  exit
when "onboarding_ready"
  seed_onboarding_ready
  exit
when "replanned"
  seed_replanned
  exit
when "grouped_today"
  seed_grouped_today
  exit
when "complete_chat_turn"
  turn = AgentTurn.queued.find(Integer(ARGV.fetch(1)))
  Ops::UpdateAgentTurn.call(actor: "owner", turn:, status: :running)
  Ops::UpdateAgentTurn.call(actor: "owner", turn:, status: :completed, reply: "There are 30 minutes left to study today.")
  exit
when "assistant_on"
  assistant(true)
  exit
when "check_in_pending"
  seed_check_in_pending
  exit
when "forgotten_timer"
  # A timer left running since this morning, and a deadline with an outcome to undo.
  StudySession.where(ended_at: 9.hours.ago..).or(StudySession.running).delete_all
  StudySession.create!(course: Course.first, started_at: 9.hours.ago, source: "timer")
  commitment = Commitment.where(due_on: Date.current..).order(:due_on, :id).first
  Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome: "met")
  exit
when "clear_check_in"
  restore_open_check_in
  exit
end

[ AiUsage, StudyPreference, IntegrationToken, ExternalContextFeed, Event, CheckIn, AgentConfirmation, AgentTurn, AgentConversation, CommitmentEvidence,
  ProgressMark, Item, List, Commitment, StudySession, Allocation, DayPlan, Course, User ].each(&:delete_all)
exit if ARGV.first == "empty"

# Today looks different from the evening on, so the owner lives where it is afternoon now, or evening
# for "owner_evening". The pages then look the same whenever the checks run.
local_hour = ARGV.first == "owner_evening" ? 20 : 14
timezone = TZInfo::Timezone.all_country_zones.find { |zone| zone.now.hour == local_hour }.identifier

now = Time.current
owner = DemoData.load(now:, timezone:)
day = StudyDay.new(owner)
today = day.date_at(now)
linear, organic, software, history = Course.order(:id).to_a

[ [ linear, 150, 105 ], [ software, 90, 70 ] ].each do |course, from, to|
  StudySession.create!(course:, started_at: now - from.minutes, ended_at: now - to.minutes, source: "manual")
end
Ops::StartTimer.call(actor: "owner", course_id: organic.id)
StudySession.running.sole.update_columns(started_at: now - 12.minutes)

conversation = AgentConversation.create!(user: owner)
turn = conversation.agent_turns.create!(status: :completed, message: "I lost an hour to an appointment. Can we make room for the lab report?",
  reply: "The lab report gets 15 minutes from the project. The login flow is still on its original date.",
  provider: "openrouter", model: "deepseek/deepseek-v4-flash")
Current.set(agent_turn: turn) do
  Ops::ReplanDay.call(actor: turn.actor, study_date: today, operation_id: "ui-replan", expected_revision: 1, entries: [
    { course_id: organic.id, minutes: 55 }, { course_id: software.id, minutes: 20 }
  ])
  Ops::RequestAgentConfirmation.call(actor: turn.actor, turn:, action: "archive_course", course_id: history.id)
end

AiUsage.record!(provider: "openrouter", model: "deepseek/deepseek-v4-flash", kind: "chat",
  input_tokens: 18_400, output_tokens: 1_900)
AiUsage.record!(provider: "openrouter", model: "anthropic/claude-sonnet-5.5", kind: "onboarding",
  input_tokens: 42_000, output_tokens: 3_600)
Ops::UpsertPreference.call(actor: "owner", label: "Never study on Sundays")
Ops::UpsertPreference.call(actor: "owner", label: "Organic Chemistry matters most this term")

puts "course=#{linear.id}"
puts "session=#{StudySession.where.not(ended_at: nil).order(:started_at).last.id}"
AutomaticBackups.new.save_today!
