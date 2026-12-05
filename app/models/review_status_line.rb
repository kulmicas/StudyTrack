# The headline and sub-line at the top of Review. Like TodayStatusLine, it applies fixed rules to plain
# facts about the trend and picks one of a few phrasings per rule, stable for the study day.
#
# The headline is the first rule that holds. The sub-line sets an honest fact next to a positive
# headline and a positive one next to an honest headline, so neither the praise nor the reality check
# stands alone. When nothing contrasts, it elaborates the headline. Display only: the planner never
# sees these facts (see DECISIONS, "Check-in and planning").
#
#   line = ReviewStatusLine.new(context)
#   line.headline  # => "6 days in a row on plan"
#   line.detail    # => "Organic Chemistry got 41% of its planned time in the last 4 weeks."
class ReviewStatusLine
  # history_days: full days since the first study or plan (nil: nothing yet).
  # week_minutes: the last 7 full days. prior_minutes: the 7-day blocks before it, newest first (≤ 4).
  # four_week_average: mean of prior_minutes. streak/best_streak: days meeting the plan.
  # best_four_weeks: the last 28 days beat every earlier 28-day run (needs 8 weeks). since: "early September".
  # behind_course: { name:, percent: } for the course furthest below its plan. week_share: % of the
  # last 7 days' planned time met (nil without a plan).
  Context = Data.define(:date, :history_days, :week_minutes, :prior_minutes, :four_week_average,
    :total_minutes, :streak, :best_streak, :best_four_weeks, :since, :behind_course, :week_share) do
    def self.build(**facts)
      new(history_days: nil, week_minutes: 0, prior_minutes: [], four_week_average: nil, total_minutes: 0,
        streak: 0, best_streak: 0, best_four_weeks: false, since: nil, behind_course: nil, week_share: nil, **facts)
    end

    def last_week = prior_minutes[0]
    def two_weeks_ago = prior_minutes[1]
  end

  STREAK = 3
  UP = 1.15
  DOWN = 0.8
  SLIPPED = 0.85
  UNDER_PLAN = 70

  # Highest priority first: [name, tone, condition].
  RULES = [
    [ :no_history, :neutral, ->(c) { c.history_days.nil? } ],
    [ :first_days, :neutral, ->(c) { c.history_days < 7 } ],
    [ :best_four_weeks, :positive, ->(c) { c.best_four_weeks } ],
    [ :slipping, :honest, ->(c) {
      c.two_weeks_ago.to_i.positive? && c.week_minutes < c.last_week && c.last_week < c.two_weeks_ago &&
        c.week_minutes <= c.two_weeks_ago * SLIPPED
    } ],
    [ :streak, :positive, ->(c) { c.streak >= STREAK } ],
    [ :back_above, :positive, ->(c) {
      c.prior_minutes.size >= 2 && c.four_week_average.to_i.positive? &&
        c.week_minutes > c.four_week_average && c.last_week < c.four_week_average
    } ],
    [ :behind_course, :honest, ->(c) { c.behind_course.present? } ],
    [ :week_up, :positive, ->(c) { c.last_week.to_i.positive? && c.week_minutes >= c.last_week * UP } ],
    [ :week_down, :honest, ->(c) { c.last_week.to_i.positive? && c.week_minutes <= c.last_week * DOWN } ],
    [ :under_plan, :honest, ->(c) { c.week_share && c.week_share < UNDER_PLAN } ],
    [ :first_week, :neutral, ->(c) { c.prior_minutes.empty? } ],
    [ :steady, :neutral, ->(_c) { true } ]
  ].freeze

  HEADLINES = {
    no_history: [ "Your review starts here", "A clean slate" ],
    first_days: [ "Off to a start", "The first days are in", "Building the baseline" ],
    first_week: [ "Your first full week: %{week}", "A first full week on the board" ],
    best_four_weeks: [ "Your best 4 weeks since %{since}", "Strongest 4 weeks since %{since}" ],
    slipping: [ "Hours have slipped two weeks running", "Two weeks of slipping hours" ],
    streak: [ "%{streak} days in a row on plan", "On plan %{streak} days running" ],
    back_above: [ "Back above your 4-week average", "Back above your usual pace" ],
    behind_course: [ "%{course} got %{percent}% of its planned time", "%{course} is behind its plan" ],
    week_up: [ "Up %{up}% on the week before", "A stronger week: up %{up}%" ],
    week_down: [ "Down %{down}% on the week before", "A lighter week: down %{down}%" ],
    under_plan: [ "%{share}% of the planned time got studied", "The plan ran ahead of the week" ],
    steady: [ "Holding steady at %{week} a week", "A steady %{week} this week" ]
  }.freeze

  LINES = {
    no_history: [
      "Start a session or agree a plan on Today. Hours, streaks and course balance build up here from your first study day."
    ],
    first_days: [
      "%{total} logged so far. The trend and the weekly comparisons fill in over the next weeks.",
      "%{total} on the board. Give it a week or two and the trend will show your rhythm."
    ],
    first_week: [
      "%{week} in the last 7 days. Next week brings the first comparison.",
      "%{total} logged so far. From next week, each week is measured against the ones before."
    ],
    best_four_weeks: [
      "The last 4 weeks are your strongest run since %{since}.",
      "No 4-week stretch since %{since} has beaten this one."
    ],
    slipping: [
      "%{week} in the last 7 days, down from %{two_ago} two weeks ago.",
      "From %{two_ago} to %{last} to %{week}: worth a look at what changed."
    ],
    streak: [
      "You’ve met the plan %{streak} days running%{record}.",
      "%{streak} planned days met in a row%{record}."
    ],
    back_above: [
      "%{week} in the last 7 days, against a %{average} weekly average.",
      "This week’s %{week} beats your %{average} average after a slower week."
    ],
    behind_course: [
      "%{course} got %{percent}% of its planned time in the last 4 weeks.",
      "Only %{percent}% of %{course}’s planned time got studied in the last 4 weeks."
    ],
    week_up: [
      "%{week} in the last 7 days, up from %{last}.",
      "%{week} this week against %{last} the week before."
    ],
    week_down: [
      "%{week} in the last 7 days, down from %{last}.",
      "%{week} this week against %{last} the week before."
    ],
    under_plan: [
      "%{share}% of the last 7 days’ planned time got studied.",
      "The last 7 days covered %{share}% of what was planned."
    ],
    steady: [
      "%{week} in the last 7 days%{against}.",
      "%{week} this week%{against}."
    ]
  }.freeze

  attr_reader :context

  def initialize(context)
    @context = context
  end

  def rule = matches.first.first
  def tone = matches.first[1]

  # The rule behind the sub-line: the first one with the opposite tone, else the headline's own.
  def detail_rule
    @detail_rule ||= begin
      wanted = { positive: [ :honest ], honest: [ :positive ], neutral: [ :positive, :honest ] }.fetch(tone)
      match = matches.drop(1).find { |_name, rule_tone| wanted.include?(rule_tone) }
      match ? match.first : rule
    end
  end

  def detail_tone = RULES.find { |name, _, _| name == detail_rule }[1]

  def headline = phrase(HEADLINES, rule)
  def detail = phrase(LINES, detail_rule)

  private
    def matches
      @matches ||= context.history_days.nil? ? RULES.first(1) : RULES.select { |_name, _tone, condition| condition.call(context) }
    end

    # Same phrasing all study day, different across days and rules.
    def phrase(table, name)
      phrases = table.fetch(name)
      index = Digest::SHA256.hexdigest("#{context.date.iso8601}:#{name}:#{table.equal?(LINES)}").to_i(16) % phrases.size
      phrases[index].gsub(/%\{(\w+)\}/) { values.fetch(Regexp.last_match(1).to_sym) }
    end

    def values
      @values ||= build_values
    end

    def build_values
      c = context
      behind = c.behind_course || {}
      {
        since: c.since, streak: c.streak, total: minutes_text(c.total_minutes),
        week: minutes_text(c.week_minutes), last: minutes_text(c.last_week), two_ago: minutes_text(c.two_weeks_ago),
        average: minutes_text(c.four_week_average),
        against: (c.four_week_average ? ", close to your #{minutes_text(c.four_week_average)} average" : ""),
        record: (c.streak >= c.best_streak && c.streak >= 5 ? ", your longest run in 12 weeks" : ""),
        course: behind[:name], percent: behind[:percent], share: c.week_share,
        up: change.to_i, down: -change.to_i
      }.transform_values(&:to_s)
    end

    # The last 7 days against the week before, in whole percent.
    def change
      last = context.last_week.to_i
      (100.0 * (context.week_minutes - last) / last).round if last.positive?
    end

    def minutes_text(minutes)
      minutes = minutes.to_i
      return "#{minutes} min" if minutes < 60

      hours, rest = minutes.divmod(60)
      rest.zero? ? "#{hours} h" : "#{hours} h #{rest} min"
    end
end
