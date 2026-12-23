require "test_helper"

class TermOverviewTest < ActiveSupport::TestCase
  # A Wednesday.
  NOW = Time.utc(2026, 12, 2, 12)

  setup do
    @owner = User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 5)
    @math = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278", weekly_minutes: 300)
    @art = Ops::UpsertCourse.call(actor: "owner", name: "Art", color: "#334499")
  end

  def overview = TermOverview.new(@owner, now: NOW)
  def session(course, from, to) = StudySession.create!(course:, started_at: from, ended_at: to, source: "manual")
  def deadline(course, title, on, **rest) = Ops::UpsertCommitment.call(actor: "owner", course_id: course.id, title:, due_on: on, **rest)

  test "the week runs from Monday's rollover and sums seconds before rounding" do
    # Sunday night before the rollover belongs to last week; only the part after it counts.
    session(@math, Time.utc(2026, 11, 30, 4), Time.utc(2026, 11, 30, 6))
    session(@math, Time.utc(2026, 12, 1, 10), Time.utc(2026, 12, 1, 10, 10, 30))
    session(@math, Time.utc(2026, 12, 2, 10), Time.utc(2026, 12, 2, 10, 10, 30))
    math = overview.standings.first

    assert_equal "Math", math.course.name
    assert_equal 81, math.minutes
    assert_equal 219, math.left
    assert_equal Date.new(2026, 12, 2), math.last_studied_on
    assert_equal 5, overview.week.days_left
    assert_equal [ 60, 81 ], StudyWeek.recent(2, study_day: overview.study_day, date: overview.date, now: NOW, course: @math).map { |week| week.minutes_for(@math) }
  end

  test "a course without a target has none, and a met target leaves nothing" do
    session(@math, Time.utc(2026, 12, 1, 6), Time.utc(2026, 12, 1, 12))
    math, art = overview.standings
    assert_nil art.target
    assert_nil art.left
    assert_nil art.last_studied_on
    assert_equal 0, math.left
    assert_equal 1.0, math.progress
  end

  test "deadlines are grouped by week, past ones wait for an answer" do
    past = deadline(@math, "PS1", Date.new(2026, 11, 30))
    soon = deadline(@math, "PS2", Date.new(2026, 12, 4), kind: "submission")
    exam = deadline(@art, "Final", Date.new(2026, 12, 15), kind: "exam")
    far = deadline(@art, "Retake", Date.new(2027, 3, 1), kind: "exam")
    list = Ops::UpsertList.call(actor: "owner", course_id: @math.id, name: "Problems",
      items: [ { label: "1", commitment_id: soon.id }, { label: "2", commitment_id: soon.id }, { label: "3" } ])
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "1" ], done_on: Date.new(2026, 12, 2), today: Date.new(2026, 12, 2))

    view = overview
    assert_equal [ past ], view.unanswered
    assert_equal [ [ Date.new(2026, 11, 30), [ soon ] ], [ Date.new(2026, 12, 14), [ exam ] ], [ Date.new(2027, 3, 1), [ far ] ] ],
      view.weeks.map { |week| [ week.starts_on, week.commitments ] }
    assert_equal [ 1, 0, 1, 0, 0, 0, 0, 0 ], view.strip.map { |week| week.commitments.size }

    math = view.standings.first
    assert_equal soon, math.next_deadline
    assert_equal [ 1, 2, 1 ], [ math.runway.done, math.runway.total, math.unanswered ]
    assert_equal [ 1, 3 ], [ math.work_done, math.work_total ]
  end
end
