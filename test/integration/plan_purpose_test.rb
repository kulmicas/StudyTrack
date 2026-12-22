require "test_helper"

# The plan's purpose on screen, in the assistant's context and through the API.
class PlanPurposeTest < ActionDispatch::IntegrationTest
  NOON = Time.utc(2026, 11, 29, 12)

  setup do
    travel_to NOON
    @owner = User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 5)
    @today = Date.new(2026, 11, 29)
    @math = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#5b6fd6")
    @econ = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#e0803c")
  end

  test "old deadlines without an outcome never hide what is due next" do
    12.times { |index| deadline(@econ, "Old #{index}", @today - 20 + index) }
    exam = deadline(@math, "Exam", @today + 1)

    get root_path
    assert_select ".commitments li", text: /Exam/
    assert_select ".commitments li", text: /Needs an answer/, count: 4
    assert_select ".commitments a", /8 older deadlines still need an answer/

    context = Agent::ViewContext.new(@owner)
    [ context.planning, context.check_in(date: @today, tomorrow_revision: 0) ].each do |data|
      assert_equal [ exam.id ], data[:commitments].pluck(:id)
      assert_equal 1, data[:commitments].sole[:days_left]
      assert_equal 6, data[:overdue_commitments].size
      assert_equal 6, data[:not_shown][:overdue_commitments]
    end
  end

  test "the assistant sees work in every course and is told when something is left out" do
    30.times { |index| list(@math, "Math #{index}", [ "Unit #{index}" ]) }
    essay = deadline(@econ, "Essay", @today + 4)
    list(@econ, "Essay work", %w[Outline Draft Sources Notes Review], commitment_id: essay.id)

    context = Agent::ViewContext.new(@owner)
    [ context.planning, context.check_in(date: @today, tomorrow_revision: 0), context.onboarding ].each do |data|
      assert_includes data[:lists].pluck("name", :name).flatten, "Essay work"
      assert_equal 7, data[:not_shown][:lists]
      row = data[:commitments].find { |commitment| commitment["id"] == essay.id }
      assert_equal({ open: 5, total: 5, needed_per_day: 2 }, row[:work].symbolize_keys)
    end
  end

  test "Today, the check-in, Review and the assistant agree on how the day went" do
    plan([ @math, 60 ], [ @econ, 60 ], matters_most: @math.id)
    study(@econ, 121)

    get root_path
    assert_select "[data-status-rule=matters_most]", /Math/
    assert_select ".allocations > li:first-child", /Math.*Matters most/m
    assert_select "select[name=course_id] option[selected]", "Math"
    get check_in_path
    assert_select "section[aria-labelledby=check-in-facts] li", text: /Math.*Mattered most.*0 \/ 60 min\s*\z/m
    assert_not ReviewOverview.new(@owner).today_day.kept?
    assert_equal false, Agent::ViewContext.new(@owner).planning[:plans].first[:plan_kept]

    # Re-planned to a smaller Math: the new plan is what counts, everywhere.
    study(@math, 20, hour: 4)
    plan([ @math, 20 ])
    get root_path
    assert_select "[data-status-rule=plan_done]"
    get check_in_path
    assert_select "section[aria-labelledby=check-in-facts]", /of 1 h 20 min.*Re-planned from 2 h\./m
    assert_select "section[aria-labelledby=check-in-facts] li", text: /Math.*20 \/ 20 min\s*kept/m
    assert ReviewOverview.new(@owner).today_day.kept?
    assert_equal true, Agent::ViewContext.new(@owner).planning[:plans].first[:plan_kept]
  end

  test "the plan editor sets what matters most and what the time is for" do
    exam = deadline(@math, "Exam", @today + 3)
    get edit_day_plan_path(@today)
    assert_select "select[name=matters_most] option", 3
    assert_select "select[name='allocations[][commitment_id]'] option", text: /Exam/

    patch day_plan_path(@today), params: { expected_revision: 0, operation_id: SecureRandom.uuid, decision: "agree",
      matters_most: @math.id, allocations: [ { course_id: @math.id, commitment_id: exam.id, minutes: "60" }, { course_id: @econ.id, minutes: "30" } ] }
    assert_redirected_to root_path
    follow_redirect!
    assert_select "[data-focus-deadline]", "For Exam · 3 days"
    assert_equal @math, DayPlan.sole.priority_course

    get edit_day_plan_path(@today)
    assert_select "select[name=matters_most] option[selected]", "Math"
    assert_select "select[name='allocations[][commitment_id]'] option[selected]", /Exam/
    patch day_plan_path(@today), params: { expected_revision: 1, operation_id: SecureRandom.uuid, matters_most: "",
      allocations: [ { course_id: @math.id, commitment_id: "", minutes: "60" } ] }
    assert_nil DayPlan.sole.priority_course
    assert_nil Allocation.find_by!(course: @math).commitment
  end

  test "the API reads and writes the plan's purpose" do
    exam = deadline(@math, "Exam", @today + 3)
    secret = Ops::CreateIntegrationToken.call(actor: "owner", name: "planner", scopes: %w[read plan:write])
    headers = { "Authorization" => "Bearer #{secret}", "Idempotency-Key" => "plan-write-1" }
    put "/api/v1/day_plans/#{@today}", params: { allocations: [ { course_id: @math.id, minutes: 60, commitment_id: exam.id } ],
      matters_most_course_id: @math.id, expected_event_id: Event.maximum(:id) }, headers:, as: :json
    assert_response :ok
    today = response.parsed_body.fetch("today")
    row = today.fetch("courses").sole
    assert_equal [ false, true, false, "Exam" ], [ today["plan_kept"], row["matters_most"], row["kept"], row.dig("deadline", "title") ]

    put "/api/v1/day_plans/#{@today}", params: { allocations: [ { course_id: @math.id, minutes: 60 } ],
      matters_most_course_id: @econ.id, expected_event_id: Event.maximum(:id) }, headers: headers.merge("Idempotency-Key" => "plan-write-2"), as: :json
    assert_response :unprocessable_entity
  end

  test "a timezone change says when it applies" do
    study(@math, 30)
    patch study_day_settings_path, params: { user: { timezone: "America/Los_Angeles", rollover_hour: 5 } }
    assert_equal "Study day settings saved. They apply from your next study day.", flash[:notice]
  end

  private
    def deadline(course, title, due_on)
      Ops::UpsertCommitment.call(actor: "owner", course_id: course.id, title:, due_on:)
    end

    def list(course, name, labels, **attributes)
      Ops::UpsertList.call(actor: "owner", course_id: course.id, name:, items: labels.map { |label| { label:, **attributes } })
    end

    def study(course, minutes, hour: 0)
      from = Time.utc(2026, 11, 29, 5) + hour.hours
      StudySession.create!(course:, started_at: from, ended_at: from + minutes.minutes, source: "manual")
    end

    def plan(*targets, **options)
      Ops::ReplanDay.call(actor: "owner", study_date: @today, operation_id: SecureRandom.uuid, decision: "agree",
        expected_revision: DayPlan.for_date(@today).revision,
        entries: targets.map { |course, minutes| { course_id: course.id, minutes: } }, **options)
    end
end
