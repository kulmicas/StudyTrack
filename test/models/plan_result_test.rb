require "test_helper"

class PlanResultTest < ActiveSupport::TestCase
  setup do
    travel_to Time.utc(2026, 11, 29, 12)
    @owner = User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 5)
    @day = StudyDay.new(@owner)
    @today = @day.date_at
    @math = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#5b6fd6")
    @econ = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#e0803c")
    @exam = Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "Exam", due_on: @today + 3)
    @list = Ops::UpsertList.call(actor: "owner", course_id: @math.id, name: "Chapters",
      items: [ { label: "Ch 1", commitment_id: @exam.id }, { label: "Ch 2", commitment_id: @exam.id } ])
    @items = @list.items.order(:id).to_a
  end

  test "finishing the chosen work early keeps a target, and so does spending its time" do
    plan([ @math, 60 ], [ @econ, 60 ], items: @items)
    study(@math, 10)
    finish("Ch 1")
    assert_not result.target(@math.id).kept?
    assert_equal 50, result.target(@math.id).minutes_left

    finish("Ch 2")
    math = result.target(@math.id)
    assert math.kept?
    assert_equal [ 1.0, 0, 60 ], [ math.progress, math.minutes_left, math.minutes_covered ]
    assert_equal @exam, math.commitment, "work chosen for one deadline says what the time is for"

    study(@econ, 55, hour: 2)
    assert_not result.target(@econ.id).kept?
    assert_equal [ 95, 5 ], [ result.percent, result.minutes_left ]
    study(@econ, 1, hour: 4)
    assert result.complete?
    assert_equal 100, result.percent
  end

  test "time given after the chosen work is done is judged by time" do
    plan([ @math, 60 ], [ @econ, 30 ], items: @items)
    study(@math, 10)
    finish("Ch 1")
    plan([ @math, 45 ], items: @items.first(1), actor: "agent:test")
    assert_not result.target(@math.id).kept?, "Ch 2 left the plan, but 35 minutes remain"
    assert_equal 35, result.target(@math.id).minutes_left

    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.find_by!(entity_type: "DayPlan").id)
    finish("Ch 2")
    assert result.target(@math.id).kept?
    plan([ @math, 60 ], [ @econ, 45 ], items: @items)
    assert result.target(@math.id).kept?, "changing another course leaves finished work finished"
  end

  test "a short stretch added by a re-plan still has to be studied" do
    plan([ @math, 120 ])
    study(@math, 119)
    assert result.kept?
    plan([ @math, 125 ], actor: "agent:test")
    assert_not result.kept?
    assert_equal 6, result.minutes_left
  end

  test "extra time on one course never covers another" do
    plan([ @math, 60 ], [ @econ, 60 ])
    study(@math, 121)
    assert_not result.kept?
    assert_equal [ 50, 60 ], [ result.percent, result.minutes_left ]
  end

  test "the day is kept when what matters most is kept" do
    plan([ @math, 60 ], [ @econ, 60 ], matters_most: @math.id)
    study(@econ, 60)
    assert_not result.kept?
    study(@math, 60, hour: 2)
    assert result.kept?

    plan([ @econ, 90 ])
    assert_equal [ true, false ], [ result.kept?, result.complete? ]
  end

  test "work finished on a later day or removed that day doesn't change how the day went" do
    plan([ @math, 60 ], items: @items)
    finish("Ch 1")
    travel_to(1.day.from_now) { finish("Ch 2", on: @today + 1) }
    assert_not result.kept?

    @items.second.update!(done_on: nil, archived_at: Time.current)
    assert result.kept?, "Ch 2 was dropped during the day"
    @items.second.update!(archived_at: 2.days.from_now)
    assert_not result.kept?
  end

  test "the course that matters most must be on the plan and leaves with it" do
    error = assert_raises(Ops::Command::Rejected) { plan([ @math, 60 ], matters_most: @econ.id) }
    assert_match(/matters most/, error.message)

    plan([ @math, 60 ], [ @econ, 30 ], matters_most: @math.id)
    plan([ @math, nil ])
    assert_nil DayPlan.for_date(@today).priority_course_id
  end

  test "the evening answer to what matters most reaches tomorrow's plan with its deadline" do
    Ops::SaveCheckIn.call(actor: "owner", study_date: @today, my_rating: 4, tomorrow_load: "medium", tomorrow_focus: "commitment:#{@exam.id}")
    plan([ @math, 60 ], [ @econ, 30 ], date: @today + 1, actor: "agent:test")
    tomorrow = DayPlan.for_date(@today + 1)
    assert_equal @math, tomorrow.priority_course
    assert_equal @exam, Allocation.find_by!(study_date: @today + 1, course: @math).commitment
    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.find_by!(entity_type: "DayPlan").id)
    assert_nil tomorrow.reload.priority_course
    assert_empty tomorrow.allocations
    travel 1.minute
    Ops::SaveCheckIn.call(actor: "owner", study_date: @today, my_rating: 3, tomorrow_load: "medium", tomorrow_focus: "commitment:#{@exam.id}")
    plan([ @math, 60 ], [ @econ, 30 ], date: @today + 1, actor: "agent:test")
    assert_equal @math, tomorrow.reload.priority_course

    # A later explicit choice wins, and undo brings the old one back.
    travel 1.minute
    plan([ @econ, 45 ], date: @today + 1, actor: "agent:test", matters_most: @econ.id)
    assert_equal @econ, tomorrow.reload.priority_course
    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.where(entity_type: "DayPlan").last.id)
    assert_equal @math, tomorrow.reload.priority_course

    travel 1.minute
    plan([ @econ, 45 ], date: @today + 1, matters_most: nil)
    plan([ @econ, 50 ], date: @today + 1)
    assert_nil tomorrow.reload.priority_course
  end

  test "time can only serve a deadline of its own course" do
    essay = Ops::UpsertCommitment.call(actor: "owner", course_id: @econ.id, title: "Essay", due_on: @today + 3)
    assert_raises(ActiveRecord::RecordInvalid) do
      Ops::ReplanDay.call(actor: "owner", study_date: @today, operation_id: "wrong", expected_revision: 0,
        entries: [ { course_id: @math.id, minutes: 60, commitment_id: essay.id } ])
    end
  end

  test "changing the timezone keeps yesterday's recorded time and plan together" do
    yesterday = @today - 1
    plan([ @math, 60 ], date: yesterday)
    StudySession.create!(course: @math, started_at: @day.boundary(yesterday), ended_at: @day.boundary(yesterday) + 1.hour, source: "manual")
    Ops::UpdateStudyDay.call(actor: "owner", owner: @owner, timezone: "America/Los_Angeles", rollover_hour: 5)

    day = StudyDay.new(@owner.reload)
    activity = DayActivity.new(study_day: day, date: yesterday)
    assert_equal 60, activity.total_minutes
    assert PlanResult.for_date(study_day: day, date: yesterday, activity:).kept?
    assert_equal @today, day.date_at
  end

  test "a timezone corrected before anything is recorded applies at once" do
    Ops::UpdateStudyDay.call(actor: "owner", owner: @owner, timezone: "Asia/Tokyo", rollover_hour: 4)
    assert_empty @owner.reload.past_study_days
  end

  private
    def plan(*targets, date: @today, actor: "owner", items: nil, **options)
      Ops::ReplanDay.call(actor:, study_date: date, operation_id: SecureRandom.uuid, decision: "agree",
        expected_revision: DayPlan.for_date(date).revision, item_ids: items&.map(&:id),
        entries: targets.map { |course, minutes| { course_id: course.id, minutes: } }, **options)
    end

    def study(course, minutes, hour: 0)
      from = @day.boundary(@today) + hour.hours
      StudySession.create!(course:, started_at: from, ended_at: from + minutes.minutes, source: "manual")
    end

    def finish(label, on: @today)
      Ops::MarkItems.call(actor: "owner", list_id: @list.id, labels: [ label ], done_on: on, today: on)
    end

    def result
      PlanResult.for_date(study_day: @day, date: @today, activity: DayActivity.new(study_day: @day, date: @today, now: @day.boundary(@today + 1)))
    end
end
