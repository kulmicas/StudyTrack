require "test_helper"

class ReviewOverviewTest < ActiveSupport::TestCase
  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    @math = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#5b6fd6")
    @econ = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#e0803c")
    @now = Time.utc(2026, 11, 29, 12) # Sunday 14:00 in Helsinki
    @today = Date.new(2026, 11, 29)
  end

  test "no history means nothing to review" do
    overview = overview()
    assert_not overview.any?
    assert_empty overview.chart_days
    assert_nil overview.current_streak
    assert_equal 0, overview.best_streak.days
    assert_equal :no_history, overview.status_line.rule
  end

  test "minutes are clipped to study days and summed before rounding" do
    # Sun 29 Nov 01:00–03:30 UTC (03:00–05:30 local): 2 h on Saturday's study day, 30 min on Sunday's.
    session(@math, Time.utc(2026, 11, 29, 1), 150)
    # Two 30.5-second slivers add to one minute only when summed first.
    session(@econ, Time.utc(2026, 11, 24, 8), 0.5083)
    session(@econ, Time.utc(2026, 11, 24, 9), 0.5083)

    days = overview.days.index_by(&:date)
    assert_equal 120, days[@today - 1].minutes
    assert_equal 30, days[@today].minutes
    assert_equal 1, days[Date.new(2026, 11, 24)].minutes
    assert_equal 121, overview.this_week.minutes, "the last 7 full days leave today out"
  end

  test "a short history still gets a four-week chart that ends on today" do
    session(@math, Time.utc(2026, 11, 27, 8), 45)
    overview = overview()
    assert_equal 2, overview.history_days
    assert_equal 29, overview.chart_days.size
    assert_equal @today, overview.chart_days.last.date
    assert_nil overview.rolling_averages[@today], "today is still running"
    assert_in_delta 0.375, overview.rolling_averages[@today - 1][:studied], 0.001, "averaged over the days since the start"
    assert_nil overview.trend_percent
    assert_equal :first_days, overview.status_line.rule
  end

  test "streaks skip rest days and unplanned study, and break on a missed plan" do
    plan(@today - 6, 60)
    session(@math, at(@today - 6), 60)    # met, but before the miss
    plan(@today - 5, 60)
    session(@math, at(@today - 5), 30)    # missed: breaks
    plan(@today - 4, 30)
    session(@math, at(@today - 4), 30)    # met
    rest(@today - 3)                      # rest: skipped
    session(@econ, at(@today - 2), 20)    # unplanned study: skipped
    plan(@today - 1, 40)
    session(@math, at(@today - 1), 41)    # met
    plan(@today, 60)                      # today not met yet: doesn't break

    overview = overview()
    assert_equal 2, overview.current_streak.days
    assert_equal [ @today - 4, @today - 1 ], [ overview.current_streak.from, overview.current_streak.to ]
    assert_equal 2, overview.best_streak.days

    session(@math, at(@today), 60)
    assert_equal 3, overview().current_streak.days, "today joins once its plan is met"
  end

  test "a re-planned day is judged by the new plan, and 59 of 60 minutes is not a miss" do
    plan(@today - 2, 180)
    Ops::ReplanDay.call(actor: "owner", study_date: @today - 2, operation_id: "sick", expected_revision: 1,
      entries: [ { course_id: @math.id, minutes: 60 } ])
    session(@math, at(@today - 2), 59)
    plan(@today - 1, 60)
    session(@math, at(@today - 1), 53)

    days = overview.days.index_by(&:date)
    assert days[@today - 2].kept?
    assert_not days[@today - 1].kept?
    assert_equal 60, overview.this_week.planned - 60, "the re-planned hour counts, not the first three"
  end

  test "a day with no plan and no study ends the streak" do
    plan(@today - 3, 30)
    session(@math, at(@today - 3), 30)
    plan(@today - 1, 30)
    session(@math, at(@today - 1), 30)

    assert_equal 1, overview.current_streak.days
  end

  test "the share of the plan kept counts each course up to its own target" do
    plan(@today - 1, 60, econ: 60)
    session(@math, at(@today - 1), 120)
    session(@econ, at(@today - 1, 4), 15)

    overview = overview()
    assert_not overview.days.find { |day| day.date == @today - 1 }.kept?, "extra math doesn't cover the economics gap"
    assert_equal 62, overview.this_week.share # (60 + 15) / 120
  end

  test "course balance compares shares and flags the course furthest behind" do
    (1..4).each do |back|
      plan(@today - back, 60, econ: 60)
      session(@math, at(@today - back), 60)
      session(@econ, at(@today - back, 4), 20)
    end

    math, econ = overview.balance.sort_by { |row| row.course.name == "Math" ? 0 : 1 }
    assert_equal [ 100, 33 ], [ math.kept_percent, econ.kept_percent ]
    assert_in_delta 75.0, math.seconds_share
    assert_in_delta 50.0, econ.planned_share
    assert econ.behind?
    assert_equal econ, overview.behind_course
  end

  test "weeks, the four-week average and the trend" do
    [ [ 1, 90 ], [ 8, 60 ], [ 15, 60 ], [ 22, 60 ], [ 29, 60 ] ].each do |back, minutes|
      session(@math, at(@today - back), minutes)
    end

    overview = overview()
    assert_equal [ 90, 60, 60, 60, 60 ], overview.weeks.first(5).map(&:minutes)
    assert_equal 60, overview.four_week_average
    assert_equal 50, overview.trend_percent
  end

  test "commitments due or resolved in the window" do
    met = Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "PS1", due_on: Date.new(2026, 11, 20))
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: met.id, outcome: "met")
    Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "PS2", due_on: Date.new(2026, 11, 25))
    Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "Later", due_on: Date.new(2026, 12, 20))

    travel_to(@now) do
      assert_equal %w[PS1 PS2], overview.commitments.map(&:title)
      assert_equal({ "met" => 1, "overdue" => 1 }, overview.commitment_outcomes)
    end
  end

  private
    def overview = ReviewOverview.new(@owner, now: @now)

    # 10:00 local on the study day, plus an offset in hours.
    def at(date, hours = 0) = StudyDay.new(@owner).boundary(date) + 5.hours + hours.hours

    def session(course, started_at, minutes)
      StudySession.create!(course:, started_at:, ended_at: started_at + minutes * 60, source: "manual")
    end

    def plan(date, math, econ: nil)
      entries = [ { course_id: @math.id, minutes: math } ]
      entries << { course_id: @econ.id, minutes: econ } if econ
      Ops::ReplanDay.call(actor: "owner", study_date: date, decision: "agree", operation_id: "plan-#{date}",
        expected_revision: 0, entries:)
    end

    def rest(date)
      Ops::ReplanDay.call(actor: "owner", study_date: date, decision: "rest", operation_id: "rest-#{date}",
        expected_revision: 0, entries: [])
    end
end
