# The one line under Today's greeting. It picks the highest-priority message from plain facts about
# the day using fixed rules, and chooses one of a few phrasings per rule, stable for the whole study
# day so the line doesn't flicker on reload. No LLM: the facts are explicit (Context), so a cheap
# model could rephrase them later without guessing.
#
#   TodayStatusLine.new(context).text  # => "You're 45% through today's plan, 50 min to go."
#   TodayStatusLine.new(context).rule  # => :plan_progress
class TodayStatusLine
  # running_course/running_minutes: the running timer, if any (minutes from server start time).
  # planned_minutes/studied_minutes: today's allocations and DayActivity total.
  # due_soon: { title:, course:, days_left:, logged_minutes: } for the nearest commitment due within
  #   DUE_SOON_DAYS whose course has under LITTLE_LOGGED minutes in the last 7 days; nil otherwise.
  # evening/check_in_open: it is evening and today's check-in hasn't been sent.
  # rest_day/plan_exists: from DayPlan. sessions_today: any session overlaps today.
  Context = Data.define(:date, :running_course, :running_minutes, :planned_minutes, :studied_minutes,
    :courses_planned, :due_soon, :evening, :check_in_open, :rest_day, :plan_exists, :sessions_today, :has_courses) do
    def self.build(**facts)
      new(running_course: nil, running_minutes: 0, planned_minutes: 0, studied_minutes: 0, courses_planned: 0,
        due_soon: nil, evening: false, check_in_open: false, rest_day: false, plan_exists: false,
        sessions_today: false, has_courses: true, **facts)
    end
  end

  DUE_SOON_DAYS = 3
  LITTLE_LOGGED = 60

  # Highest priority first. Each rule is [name, condition].
  RULES = [
    [ :timer_running, ->(c) { c.running_course.present? } ],
    [ :no_courses, ->(c) { !c.has_courses } ],
    [ :check_in_due, ->(c) { c.evening && c.check_in_open } ],
    [ :rest_day, ->(c) { c.rest_day } ],
    [ :due_soon, ->(c) { c.due_soon.present? } ],
    [ :plan_done, ->(c) { c.planned_minutes.positive? && c.studied_minutes >= c.planned_minutes } ],
    [ :plan_progress, ->(c) { c.planned_minutes.positive? && c.studied_minutes.positive? } ],
    [ :plan_ready, ->(c) { c.planned_minutes.positive? } ],
    [ :studying_unplanned, ->(c) { c.sessions_today } ],
    [ :no_plan, ->(_c) { true } ]
  ].freeze

  PHRASES = {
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
        remaining: minutes_text([ context.planned_minutes - context.studied_minutes, 0 ].max),
        percent: context.planned_minutes.positive? ? (100 * context.studied_minutes / context.planned_minutes).clamp(0, 100) : 0,
        courses: context.courses_planned == 1 ? "1 course" : "#{context.courses_planned} courses",
        title: due[:title], when: when_label, when_cap: when_label.to_s.upcase_first,
        logged: minutes_text(due[:logged_minutes].to_i)
      }.transform_values(&:to_s)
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
