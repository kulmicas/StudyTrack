require "test_helper"

class DailyLoopTest < ActiveSupport::TestCase
  setup do
    travel_to Time.utc(2026, 11, 29, 12)
    owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    @day = StudyDay.new(owner)
    @date = @day.date_at
    @course = Course.create!(name: "Chemistry", color: "#638278")
    @list = @course.lists.create!(name: "Reports")
    @item = @list.items.create!(label: "Lab 3 report", due_on: @date + 2, source: "material", source_ref: "Lab manual §3")
  end

  test "replanning after a timer keeps the first agreed plan as a fact and compensates as a group" do
    edit("owner", 0, "first", 60, [ @item.id ], decision: "agree")
    start = @day.boundary(@date)
    StudySession.create!(course: @course, started_at: start, ended_at: start + 20.minutes, source: "manual")

    result = edit("agent:test", 1, "disruption", 0, [])
    baseline = DayPlan.find_by!(study_date: @date).baseline
    assert_equal 60, baseline.fetch("allocations").sole.fetch("minutes")
    assert_equal [ @item.id ], baseline.fetch("item_ids")
    snapshot = CheckInFacts.new(study_day: @day, date: @date).snapshot
    assert_equal [ 0, 20 ], snapshot.values_at("planned_minutes", "clocked_minutes"), "the day is judged by the plan as it stands"
    assert_empty snapshot.fetch("planned_items")
    assert_equal baseline, snapshot.fetch("first_agreed_plan")
    assert_equal [ 20, 40, 0 ], result.fetch("remaining").sole.values_at("recorded", "before", "after")
    assert_equal result, edit("agent:test", 1, "disruption", 0, [])
    assert_equal 1, Event.by_agent.where(entity_type: "DayPlan").count

    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.find_by!(entity_type: "DayPlan").id)
    assert_equal 60, Allocation.sole.minutes
    assert_equal @date, @item.reload.planned_on
    assert_equal @date + 2, @item.due_on
    assert_equal baseline, DayPlan.sole.baseline
    assert_equal 20.minutes, StudySession.sole.ended_at - StudySession.sole.started_at
  end

  test "unfinished work planned for today can move into tomorrow, but not back" do
    edit("owner", 0, "today", 60, [ @item.id ], decision: "agree")
    tomorrow = ->(revision, operation_id, date: @date + 1) {
      Ops::ReplanDay.call(actor: "agent:test", study_date: date, operation_id:, expected_revision: revision,
        entries: [ { course_id: @course.id, minutes: 30 } ], item_ids: [ @item.id ])
    }

    tomorrow.call(0, "carry")
    assert_equal @date + 1, @item.reload.planned_on
    assert_empty DayPlan.for_date(@date).items
    assert_equal [ @item.id ], DayPlan.for_date(@date + 1).items.ids
    today = PlanResult.for_date(study_day: @day, date: @date, activity: DayActivity.new(study_day: @day, date: @date))
    assert_equal [ 1, 0, false ], [ today.targets.sole.items, today.targets.sole.items_done, today.kept? ],
      "moving unfinished work on never makes today look finished"
    assert_equal "Agreed plan", DayPlan.for_date(@date).label

    # An item already planned for tomorrow stays out of today until it is cleared there.
    error = assert_raises(Ops::Command::Rejected) do
      edit("owner", 1, "pull-back", 60, [ @item.id ])
    end
    assert_match(/planned for a later day/, error.message)

    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.find_by!(entity_type: "DayPlan").id)
    assert_equal @date, @item.reload.planned_on
  end

  test "a failed item write rolls back allocations, revision and events" do
    edit("owner", 0, "first", 60, [ @item.id ], decision: "agree")
    events = Event.count
    reject = -> { throw :abort if will_save_change_to_planned_on? }
    Item.set_callback(:save, :before, reject)
    assert_raises(ActiveRecord::RecordNotSaved) { edit("agent:test", 1, "broken", 30, []) }
    assert_equal [ 60, @date, 1, events ], [ Allocation.sole.minutes, @item.reload.planned_on, DayPlan.sole.revision, Event.count ]
  ensure
    Item.skip_callback(:save, :before, reject) if reject
  end

  test "a newer owner edit blocks grouped undo and stale writes" do
    edit("owner", 0, "first", 60, [ @item.id ], decision: "agree")
    edit("agent:test", 1, "disruption", 30, [])
    event = Event.by_agent.find_by!(entity_type: "DayPlan")
    edit("owner", 2, "other-tab", 50, [])
    assert_raises(Ops::Command::Rejected) { Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id) }
    assert_raises(Ops::Command::Rejected) { edit("owner", 2, "stale-tab", 40, [ @item.id ]) }
    assert_equal 50, Allocation.sole.minutes
    assert_nil @item.reload.planned_on
    assert_equal 60, DayPlan.sole.baseline.fetch("allocations").sole.fetch("minutes")
  end

  test "rest, provisional and manually timed days remain distinct before agreement" do
    date = @date - 1
    plan = DayPlan.for_date(date)
    assert_equal "unplanned", plan.state
    start = @day.boundary(date)
    StudySession.create!(course: @course, started_at: start, ended_at: start + 20.minutes, source: "manual")
    assert_equal "manual", plan.state(activity: DayActivity.new(study_day: @day, date:))

    edit("owner", 0, "provisional", 35, [ @item.id ], decision: "provisional")
    assert_equal "provisional", DayPlan.sole.state
    assert_nil DayPlan.sole.baseline
    Ops::ReplanDay.call(actor: "owner", study_date: @date, operation_id: "rest", expected_revision: 1, entries: [], decision: "rest")
    assert_equal "rest", DayPlan.sole.state
    assert_nil DayPlan.sole.baseline
    assert_nil @item.reload.planned_on

    edit("owner", 2, "agree-after-rest", 25, [ @item.id ], decision: "agree")
    assert_equal "agreed", DayPlan.sole.state
    assert_equal 25, DayPlan.sole.baseline.fetch("allocations").sole.fetch("minutes")
  end

  private
    def edit(actor, expected_revision, operation_id, minutes, item_ids, decision: nil)
      Ops::ReplanDay.call(actor:, study_date: @date, operation_id:, expected_revision:, decision:,
        entries: [ { course_id: @course.id, minutes: } ], item_ids:)
    end
end
