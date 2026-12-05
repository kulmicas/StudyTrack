require "test_helper"

class DayPlanInputShapesTest < ActionDispatch::IntegrationTest
  setup do
    Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#638278" } ])
    @math = Course.find_by!(name: "Math")
    @today = Date.new(2026, 11, 29)
  end

  test "allocations may be submitted as a hash keyed by the form index" do
    travel_to(Time.utc(2026, 11, 29, 8)) do
      assert_difference "Allocation.count", 1 do
        patch day_plan_path(@today), params: {
          expected_revision: 0, operation_id: "indexed-fields", allocations: { "0" => { course_id: @math.id, minutes: "45", nudge: "Review" } }
        }
      end

      assert_redirected_to root_path
      allocation = Allocation.find_by!(course: @math, study_date: @today)
      assert_equal 45, allocation.minutes
      assert_equal "Review", allocation.nudge
    end
  end

  test "malformed allocation input returns the form instead of raising" do
    travel_to(Time.utc(2026, 11, 29, 8)) do
      [
        "45",
        { "0" => "45" },
        { "0" => { course_id: [ @math.id ], minutes: "45" } },
        { "0" => { course_id: "not-a-number", minutes: "45" } },
        { "0" => { course_id: @math.id, minutes: { nested: "45" } } }
      ].each do |allocations|
        assert_no_difference "Allocation.count" do
          patch day_plan_path(@today), params: { expected_revision: 0, operation_id: "malformed-fields", allocations: allocations }
        end

        assert_response :unprocessable_entity
        assert_select "h1", /Plan for/
      end
    end
  end

  test "a rejected edit keeps submitted course targets and work selection" do
    travel_to(Time.utc(2026, 11, 29, 8)) do
      item = @math.lists.sole.items.create!(label: "Proof 4", source: "material", source_ref: "Set 1")

      patch day_plan_path(@today), params: {
        expected_revision: 0, operation_id: "invalid-nudge", item_ids: [ "", item.id.to_s ],
        allocations: [ { course_id: @math.id, minutes: "45", nudge: "a" * 241 } ]
      }

      assert_response :unprocessable_entity
      assert_select "main#main [role=alert]", /starting point of up to 240 characters/
      assert_select "input[name='allocations[][minutes]'][value='45']"
      assert_select "input[type=checkbox][name='item_ids[]'][value='#{item.id}'][checked]"
      assert_nil item.reload.planned_on
    end
  end

  test "a newer edit in another owner session prevents grouped undo" do
    travel_to(Time.utc(2026, 11, 29, 8)) do
      item = @math.lists.sole.items.create!(label: "Proof 4", source: "material", source_ref: "Set 1")
      Ops::ReplanDay.call(actor: "owner", study_date: @today, expected_revision: 0, operation_id: "agree",
        entries: [ { course_id: @math.id, minutes: 60 } ], item_ids: [ item.id ], decision: "agree")
      Ops::ReplanDay.call(actor: "agent:test", study_date: @today, expected_revision: 1, operation_id: "edit",
        entries: [ { course_id: @math.id, minutes: 30 } ], item_ids: [])
      other_tab = open_session
      other_tab.patch day_plan_path(@today), params: { expected_revision: 2, operation_id: "owner-edit",
        allocations: [ { course_id: @math.id, minutes: "50" } ], item_ids: [ item.id.to_s ] }
      other_tab.assert_redirected_to root_path

      post undo_agent_chat_path(Event.by_agent.find_by!(entity_type: "DayPlan"))
      assert_redirected_to agent_chat_path(view: "today")
      follow_redirect!
      assert_select "[role=alert]", /changed/
      assert_equal 50, Allocation.sole.minutes
      assert_equal @today, item.reload.planned_on
      assert_equal 60, DayPlan.sole.baseline.fetch("allocations").sole.fetch("minutes")
    end
  end
end
