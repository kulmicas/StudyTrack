require "test_helper"

class TodayStatusLineTest < ActiveSupport::TestCase
  DATE = Date.new(2026, 11, 30)
  DUE = { title: "PS4", course: "Linear Algebra", days_left: 2, logged_minutes: 20 }.freeze

  def line(**facts) = TodayStatusLine.new(TodayStatusLine::Context.build(date: DATE, **facts))

  test "rules fire in priority order" do
    everything = { running_course: "Organic Chemistry", running_minutes: 42, evening: true, check_in_open: true,
      rest_day: true, due_soon: DUE, planned_minutes: 60, studied_minutes: 90, courses_planned: 2, percent: 100, plan_complete: true,
      plan_exists: true, sessions_today: true }
    expected = %i[timer_running check_in_due rest_day due_soon plan_done]
    removals = [ { running_course: nil }, { check_in_open: false }, { rest_day: false }, { due_soon: nil } ]

    facts = everything.dup
    expected.each_with_index do |rule, index|
      assert_equal rule, line(**facts).rule
      facts.merge!(removals[index]) if removals[index]
    end
  end

  test "plan states below the alerts" do
    assert_equal :plan_progress, line(planned_minutes: 120, studied_minutes: 30, percent: 25).rule
    assert_equal :plan_ready, line(planned_minutes: 120, studied_minutes: 0, percent: 0).rule
    assert_equal :studying_unplanned, line(sessions_today: true, studied_minutes: 25).rule
    assert_equal :no_plan, line.rule
  end

  test "what matters most leads until it is kept, unless another deadline is due by tomorrow" do
    focus = { course: "Math", kept: false, minutes_left: 40, items_left: 1, deadline: "Exam", days_left: 3 }
    plan = { planned_minutes: 100, studied_minutes: 60, percent: 60, matters_most: focus }

    assert_equal :matters_most, line(**plan, due_soon: DUE).rule
    (0..6).each do |offset|
      text = TodayStatusLine.new(TodayStatusLine::Context.build(date: DATE + offset, **plan)).text
      assert_includes text, "Math"
      assert_includes text, "for Exam due in 3 days"
      assert_includes text, "40 min to go"
    end
    assert_equal :due_soon, line(**plan, due_soon: DUE.merge(days_left: 1)).rule
    assert_equal :due_soon, line(**plan, matters_most: focus.merge(kept: true), due_soon: DUE).rule
    assert_equal :day_kept, line(**plan, matters_most: focus.merge(kept: true)).rule
    assert_equal :plan_done, line(**plan, matters_most: focus.merge(kept: true), plan_complete: true).rule
  end

  test "check-in only outranks the plan in the evening" do
    assert_equal :plan_progress, line(check_in_open: true, planned_minutes: 60, studied_minutes: 30, percent: 50).rule
    assert_equal :check_in_due, line(check_in_open: true, evening: true, planned_minutes: 60, studied_minutes: 30).rule
  end

  test "no_courses outranks evening check-in and no_plan" do
    assert_equal :no_courses, line(has_courses: false, evening: true, check_in_open: true).rule
    assert_match(/course/i, line(has_courses: false).text)
  end

  test "text uses the facts" do
    running = line(running_course: "Organic Chemistry", running_minutes: 42).text
    assert_match(/42 min into Organic Chemistry/, running)

    progress = line(planned_minutes: 170, studied_minutes: 77, percent: 45, minutes_left: 93).text
    assert_match(/45%|1 h 33 min to go|1 h 17 min logged of 2 h 50 min/, progress)

    due = line(due_soon: DUE).text
    assert_includes due, "PS4"
    assert_includes due, "20 min"
  end

  test "phrasing is stable within a day and varies across days" do
    facts = { planned_minutes: 170, studied_minutes: 77, percent: 45, minutes_left: 93 }
    assert_equal line(**facts).text, line(**facts).text

    texts = (0..30).map { |offset| TodayStatusLine.new(TodayStatusLine::Context.build(date: DATE + offset, **facts)).text }
    assert_operator texts.uniq.size, :>, 1
    assert texts.none? { |text| text.include?("%{") }
  end
end
