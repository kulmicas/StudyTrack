require "test_helper"
require Rails.root.join("db/demo_data")

class DemoDataTest < ActiveSupport::TestCase
  setup do
    @now = Time.current
    @owner = DemoData.load(now: @now)
    @study_day = StudyDay.new(@owner)
    @today = @study_day.date_at(@now)
  end

  test "courses keep the design order and palette" do
    assert_equal [
      [ "Linear Algebra", "#e85d6a" ],
      [ "Organic Chemistry", "#19a7ce" ],
      [ "Software Project", "#4664d9" ],
      [ "History of Architecture", "#f4c95d" ]
    ], Course.order(:id).pluck(:name, :color)
    assert_equal 4, Course.active.count
  end

  test "commitments sit around the study day" do
    assert_equal({
      "PS1" => -30,
      "PS2" => -16,
      "Lab report 4" => -12,
      "PS3" => -2,
      "PS4 Determinants" => 3,
      "Lab report 5" => 5,
      "Midterm" => 10,
      "Final exam" => 18
    }, Commitment.order(:due_on, :id).to_h { |commitment| [ commitment.title, (commitment.due_on - @today).to_i ] })

    ps3 = Commitment.find_by!(title: "PS3")
    assert_equal "Linear Algebra", ps3.course.name
    assert_nil ps3.outcome
    assert ps3.overdue?(@study_day, now: @now)
    assert_equal %w[met met missed], Commitment.where(title: [ "PS1", "PS2", "Lab report 4" ]).order(:due_on).pluck(:outcome)
  end

  test "today's plan mirrors the design" do
    assert_equal({
      "Linear Algebra" => 60,
      "Organic Chemistry" => 60,
      "Software Project" => 30,
      "History of Architecture" => 20
    }, Allocation.where(study_date: @today).joins(:course).pluck("courses.name", :minutes).to_h)

    items = DayPlan.for_date(@today).items.includes(list: :course).to_a
    assert_equal [
      [ "Linear Algebra", "2.1 Determinants in-text questions" ],
      [ "Linear Algebra", "PS4 Determinants Q1–6" ],
      [ "Organic Chemistry", "Lab report 5: results section and table" ],
      [ "Software Project", "Login flow merged to main, tests passing" ]
    ], items.map { |item| [ item.list.course.name, item.label ] }

    determinants = items.find { |item| item.label == "2.1 Determinants in-text questions" }
    assert_equal @today, determinants.done_on
    assert items.reject { |item| item == determinants }.none?(&:done?)
  end

  test "history matches the weekly chart and the check-ins" do
    DemoData::WEEKLY.each_with_index do |bars, index|
      date = @today - (DemoData::WEEKLY.length - index)
      sessions = StudySession.where(started_at: @study_day.interval(date)).to_a

      if bars.nil?
        assert_empty sessions, "expected a rest day on #{date}"
      else
        assert_equal bars.sum, sessions.sum { |session| ((session.ended_at - session.started_at) / 60).round }
        assert sessions.all? { |session| session.ended_at.present? }
      end
    end

    assert_equal [ 4, 3, 4, 2, 4 ], (6.downto(2)).map { |back| CheckIn.for_date(@today - back)&.my_rating }
    assert_nil CheckIn.for_date(@today - 1)
    assert_nil CheckIn.for_date(@today)
  end

  test "twelve weeks of history give Review a trend" do
    overview = ReviewOverview.new(@owner, now: @now)
    assert_equal @today - 83, overview.history_start
    assert_equal 5, overview.current_streak.days
    assert_operator overview.best_streak.days, :>, 5
    assert overview.behind_course
    assert_equal "Organic Chemistry", overview.behind_course.course.name
    assert_equal :streak, overview.status_line.rule
    assert_equal :behind_course, overview.status_line.detail_rule
  end
end
