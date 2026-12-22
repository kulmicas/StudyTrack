# The one line under Today's greeting. It picks the highest-priority message from plain facts about
# the day using fixed rules, and chooses one of a few phrasings per rule, stable for the whole study
# day so the line doesn't flicker on reload. No LLM: the facts are explicit (Context), so a cheap
# model could rephrase them later without guessing.
#
#   TodayStatusLine.new(context).text  # => "You're 45% through today's plan, 50 min to go."
#   TodayStatusLine.new(context).rule  # => :plan_progress
class TodayStatusLine
  # running_course/running_minutes: the running timer, if any (minutes from server start time).
  # planned_minutes/studied_minutes: today's allocations and DayActivity total. courses_planned,
  # minutes_left, percent, plan_complete: from today's PlanResult.
  # matters_most: { course:, kept:, minutes_left:, items_left:, deadline:, days_left: }, or nil.
  # due_soon: { title:, course:, days_left:, logged_minutes: } for the nearest commitment due within
  #   DUE_SOON_DAYS whose course has under LITTLE_LOGGED minutes in the last 7 days; nil otherwise.
  # evening/check_in_open: it is evening and today's check-in hasn't been sent.
  # rest_day/plan_exists: from DayPlan. sessions_today: any session overlaps today.
  Context = Data.define(:date, :running_course, :running_minutes, :planned_minutes, :studied_minutes,
    :courses_planned, :minutes_left, :percent, :plan_complete, :matters_most, :due_soon, :evening, :check_in_open, :rest_day, :plan_exists, :sessions_today, :has_courses) do
    def self.build(**facts)
      new(running_course: nil, running_minutes: 0, planned_minutes: 0, studied_minutes: 0, courses_planned: 0,
        minutes_left: 0, percent: nil, plan_complete: false, matters_most: nil, due_soon: nil, evening: false, check_in_open: false, rest_day: false, plan_exists: false,
        sessions_today: false, has_courses: true, **facts)
    end
  end

  DUE_SOON_DAYS = 3
  LITTLE_LOGGED = 60

  # Highest priority first. Each rule is [name, condition].
  RULES = [
    [ :timer_forgotten, ->(c) { c.running_course.present? && c.running_minutes >= StudySession::LONG.in_minutes } ],
    [ :timer_running, ->(c) { c.running_course.present? } ],
    [ :no_courses, ->(c) { !c.has_courses } ],
    [ :check_in_due, ->(c) { c.evening && c.check_in_open } ],
    [ :rest_day, ->(c) { c.rest_day } ],
    # What matters most today comes before other deadlines, unless one is due by tomorrow.
    [ :due_soon, ->(c) { c.due_soon && (c.due_soon[:days_left] <= 1 || c.matters_most.nil? || c.matters_most[:kept]) } ],
    [ :matters_most, ->(c) { c.matters_most && !c.matters_most[:kept] } ],
    [ :plan_done, ->(c) { c.plan_complete } ],
    [ :day_kept, ->(c) { c.matters_most&.fetch(:kept) } ],
    [ :plan_progress, ->(c) { c.percent.to_i.positive? } ],
    [ :plan_ready, ->(c) { c.percent && c.planned_minutes.positive? } ],
    [ :studying_unplanned, ->(c) { c.sessions_today } ],
    [ :no_plan, ->(_c) { true } ]
  ].freeze

  PHRASES = {
    timer_forgotten: [
      "The %{course} timer has run for %{running}. If you stopped earlier, stop it now and correct the end time."
    ],
    timer_running: [
      "%{running} into %{course}. Stay with it.",
      "%{running} into %{course}. Keep going.",
      "You’re %{running} into %{course}. Nice and steady."
    ],
    no_courses: [
      "No courses set up yet. Paste a syllabus or rough notes and StudyTrack will sort them out.",
      "Start by setting up your courses. StudyTrack handles deadlines, coursework and today’s plan.",
      "Tell StudyTrack what you’re studying to set up your courses and plan today."
    ],
    check_in_due: [
      "Time to close the day. Your check-in sets up tomorrow.",
      "Evening check-in is open. Two minutes now makes tomorrow easier.",
      "How did today go? A quick check-in plans tomorrow."
    ],
    rest_day: [
      "Rest day. Nothing is planned, and that’s the plan.",
      "A rest day. Let today recharge you for tomorrow.",
      "Rest day today. The work will still be there tomorrow."
    ],
    due_soon: [
      "%{title} is due %{when}, with %{logged} on %{course} this week. Worth some time today.",
      "%{title} lands %{when}. %{course} has had %{logged} this week, so start there.",
      "%{when_cap}: %{title}. Only %{logged} on %{course} this week."
    ],
    matters_most: [
      "%{focus} matters most today%{focus_for}: %{focus_left} to go.",
      "Keep %{focus} and today counts%{focus_for}: %{focus_left} to go.",
      "Today is about %{focus}%{focus_for}. %{focus_left} to go."
    ],
    day_kept: [
      "%{focus} is done, and that’s what mattered most. The rest is a bonus.",
      "What mattered most is done: %{focus}. Today counts.",
      "Today counts: %{focus} is done. Keep going if you have it in you."
    ],
    plan_done: [
      "Today’s plan is done: %{studied} logged. Anything more is a bonus.",
      "Plan complete with %{studied} logged. Well played.",
      "You’ve covered today’s plan. %{studied} logged."
    ],
    plan_progress: [
      "You’re %{percent}% through today’s plan, %{remaining} to go.",
      "%{percent}% of today’s plan is done, %{remaining} to go.",
      "%{studied} logged of %{planned} planned."
    ],
    plan_ready: [
      "%{planned} planned across %{courses}.",
      "Today’s plan: %{planned} across %{courses}. Pick one and press start.",
      "%{planned} on the plan today. The first ten minutes are the hardest."
    ],
    studying_unplanned: [
      "%{studied} logged today without a plan. Want to set one?",
      "No plan today, but %{studied} logged already.",
      "%{studied} so far today. A plan would help you pace the rest."
    ],
    no_plan: [
      "No plan yet. Give each course some minutes, or ask StudyTrack to plan the day.",
      "Nothing planned yet. A small plan beats a perfect one.",
      "Today is open. Set a plan to make it count."
    ]
  }.freeze

  attr_reader :context

  def initialize(context)
    @context = context
  end

  def rule
    @rule ||= RULES.find { |_name, condition| condition.call(context) }.first
  end

  def text
    phrases = PHRASES.fetch(rule)
    phrases[stable_index(phrases.size)].gsub(/%\{(\w+)\}/) { values.fetch(Regexp.last_match(1).to_sym) }
  end

  private
    # Same phrasing all study day, different across days and rules.
    def stable_index(size)
      Digest::SHA256.hexdigest("#{context.date.iso8601}:#{rule}").to_i(16) % size
    end

    def values
      @values ||= build_values
    end

    def build_values
      due = context.due_soon || {}
      when_label = due_label(due[:days_left])
      {
        course: context.running_course, running: minutes_text(context.running_minutes),
        studied: minutes_text(context.studied_minutes), planned: minutes_text(context.planned_minutes),
        remaining: minutes_text(context.minutes_left), percent: context.percent,
        focus: context.matters_most&.fetch(:course), focus_for:, focus_left:,
        courses: context.courses_planned == 1 ? "1 course" : "#{context.courses_planned} courses",
        title: due[:title], when: when_label, when_cap: when_label.to_s.upcase_first,
        logged: minutes_text(due[:logged_minutes].to_i)
      }.transform_values(&:to_s)
    end

    # ", for PS4 due tomorrow", when the time serves a deadline.
    def focus_for
      focus = context.matters_most
      return if focus.nil? || focus[:deadline].nil? || focus[:days_left].negative?

      ", for #{focus[:deadline]} due #{due_label(focus[:days_left])}"
    end

    def focus_left
      focus = context.matters_most or return
      return minutes_text(focus[:minutes_left]) if focus[:minutes_left].positive?

      focus[:items_left] == 1 ? "1 item" : "#{focus[:items_left]} items"
    end

    def due_label(days)
      case days
      when nil then nil
      when ..0 then "today"
      when 1 then "tomorrow"
      else "in #{days} days"
      end
    end

    def minutes_text(minutes)
      minutes = minutes.to_i
      return "#{minutes} min" if minutes < 60

      hours, rest = minutes.divmod(60)
      rest.zero? ? "#{hours} h" : "#{hours} h #{rest} min"
    end
end
