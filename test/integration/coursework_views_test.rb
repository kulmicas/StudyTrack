require "test_helper"

class CourseworkViewsTest < ActionDispatch::IntegrationTest
  setup do
    @now = Time.utc(2026, 11, 29, 8)
    @owner = Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Economics", color: "#638278" }, { name: "Physics", color: "#334499" } ])
    @economics = Course.find_by!(name: "Economics")
    @physics = Course.find_by!(name: "Physics")
    @today = @now.to_date
  end

  test "the course page renders stored display styles as plain rows" do
    travel_to(@now) do
      @economics.update!(brief_md: "# How to pass\n\nRead **actively** and do <script>alert(1)</script> problems.\n\n- Sections\n- Problems")
      textbook = Ops::UpsertList.call(actor: "owner", course_id: @economics.id,
        name: "Textbook", display: "grid", target_on: @today + 4,
        items: [ { label: "1.1", group_label: "1" },
                 { label: "1.2", group_label: "1" },
                 { label: "2.1", group_label: "2", due_on: @today + 2 } ])
      textbook.items.find_by!(label: "2.1").update!(planned_on: @today - 1)
      Ops::MarkItems.call(actor: "owner", list_id: textbook.id, labels: [ "1.1" ], done_on: @today, today: @today)
      Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Weekly", display: "checklist",
        items: [ { label: "W1", title: "Problem set", due_on: @today + 2 } ])
      counter = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Past papers", display: "counter",
        items: [ { label: "P1" }, { label: "P2" }, { label: "P3" } ])
      Ops::MarkItems.call(actor: "owner", list_id: counter.id, labels: [ "P1" ], done_on: @today, today: @today)
      stages = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Project", display: "stages",
        items: [ { label: "Proposal" }, { label: "Prototype" }, { label: "Ship" } ])
      Ops::MarkItems.call(actor: "owner", list_id: stages.id, labels: [ "Proposal" ], done_on: @today, today: @today)
      Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Essay", display: "slider",
        items: [ { label: "Draft" } ])
      commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @economics.id,
        title: "Problem set 4", due_on: @today + 3, due_time: "18:00")

      get course_path(@economics)

      assert_response :success
      assert_select "h1", "Economics"
      assert_select ".markdown strong", "actively"
      assert_select ".markdown script", count: 0
      assert_select ".markdown li", count: 2

      # The empty implicit Loose list is hidden; the five real lists remain.
      assert_select ".list-section", count: 5
      assert_select "#list_#{@economics.lists.find_by!(name: "Loose").id}", count: 0
      assert_select ".item-grid, .item-counter, .item-sliders, .item-stages", count: 0
      assert_select ".item-checklist", count: 5
      # Pace is not shown, and a deadline in the owner's own timezone doesn't repeat it.
      assert_select ".list-facts", text: /lately/, count: 0
      assert_select ".commitments", text: /#{Regexp.escape(User.sole.timezone)}/, count: 0
      assert_select ".list-facts", /1 of 3 done/
      assert_select ".list-facts", /need 0\.4\/day/
      assert_select ".list-facts", /slipped item/
      assert_select "#list_#{@economics.lists.find_by!(name: "Weekly").id} .list-facts", "next due Tue 1 Dec"
      assert_select ".list-facts", text: /\b0 of|0\.0\/day/, count: 0

      assert_select ".commitments", /Problem set 4/
      assert_select ".commitments", /In 3 days/
      assert_select ".commitment-outcomes button", count: 2
      assert_select ".commitment-outcomes button", "Done"
      assert_equal [ "met", "missed", "dropped" ], Commitment::OUTCOMES
      assert_equal "18:00", commitment.due_time
    end
  end

  test "ticking and unticking items writes done_on with the owner actor" do
    travel_to(@now) do
      list = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Weekly",
        display: "checklist", items: [ { label: "W1" } ])
      item = list.items.sole

      patch item_completion_path(item), params: { done: "1" }
      assert_redirected_to course_path(@economics)
      assert_equal @today, item.reload.done_on
      assert_equal "mark_items", Event.last.op
      assert_equal "owner", Event.last.actor

      follow_redirect!
      assert_select ".is-done .item-label", "W1"

      patch item_completion_path(item), params: { done: "0" }
      assert_nil item.reload.done_on
      follow_redirect!
      assert_select ".is-done", count: 0
    end
  end

  test "a retried tick keeps the first completion date and writes no second event" do
    item = nil
    travel_to(@now) do
      list = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Weekly",
        display: "checklist", items: [ { label: "W1" } ])
      item = list.items.sole

      patch item_completion_path(item), params: { done: "1" }
      assert_redirected_to course_path(@economics)
      assert_equal @today, item.reload.done_on
    end
    events = Event.where(entity_type: "Item", entity_id: item.id).count

    travel_to(@now + 1.day) do
      patch item_completion_path(item), params: { done: "1" }
      assert_redirected_to course_path(@economics)
    end

    assert_equal @today, item.reload.done_on
    assert_equal events, Event.where(entity_type: "Item", entity_id: item.id).count
  end

  test "the course page bulk-loads items including old slider lists" do
    travel_to(@now) do
      2.times do |index|
        Ops::UpsertList.call(actor: "owner", course_id: @economics.id,
          name: "Slider #{index}", display: "slider", items: [ { label: "S#{index}" } ])
      end

      get course_path(@economics)
      before = count_queries { get course_path(@economics) }

      2.times do |index|
        Ops::UpsertList.call(actor: "owner", course_id: @economics.id,
          name: "Extra slider #{index}", display: "slider", items: [ { label: "E#{index}" } ])
      end
      after = count_queries { get course_path(@economics) }

      assert_operator after, :<=, before + 1,
        "adding lists and slider items must not add per-row queries (before: #{before}, after: #{after})"
    end
  end

  test "a tick after the owner's local rollover uses the study date" do
    User.sole.update!(timezone: "Asia/Tokyo", rollover_hour: 5)
    travel_to(Time.utc(2026, 11, 29, 22)) do
      list = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Weekly",
        display: "checklist", items: [ { label: "W1" } ])
      item = list.items.sole

      patch item_completion_path(item), params: { done: "1" }

      assert_redirected_to course_path(@economics)
      assert_equal Date.new(2026, 11, 30), item.reload.done_on
    end
  end

  test "old progress marks remain in JSON export" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Essay",
      display: "slider", items: [ { label: "Draft" } ])
    item = list.items.sole
    mark = item.progress_marks.create!(percent: 60, actor: "owner", on: @today)
    assert_nil item.reload.done_on
    assert_equal [ mark.id, 60 ], DataExport.new.call.fetch("progress_marks").sole.values_at("id", "percent")
  end

  test "the owner records a commitment outcome from the course page" do
    travel_to(@now) do
      commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @economics.id,
        title: "Midterm", due_on: @today + 1)

      patch commitment_outcome_path(commitment), params: { outcome: "met" }

      assert_redirected_to course_path(@economics)
      assert_equal "met", commitment.reload.outcome
    end
  end

  test "today shows planned items inside allocation rows and done work outside the plan" do
    travel_to(@now) do
      Allocation.create!(course: @economics, study_date: @today, minutes: 60)
      planned = Ops::UpsertList.call(actor: "owner", course_id: @economics.id, name: "Weekly",
        display: "checklist", items: [
          { label: "W1" },
          { label: "W2" },
          { label: "W3" },
          { label: "W4", done_on: @today },
          { label: "W5" }
        ])
      planned.items.where(label: %w[W1 W2]).update_all(planned_on: @today)
      planned.items.find_by!(label: "W3").update!(planned_on: @today + 1)
      planned.items.find_by!(label: "W5").update!(planned_on: @today - 1)
      Ops::MarkItems.call(actor: "owner", list_id: planned.id, labels: [ "W1" ], done_on: @today, today: @today)
      Ops::MarkItems.call(actor: "owner", list_id: planned.id, labels: [ "W4", "W5" ], done_on: @today, today: @today)

      get root_path

      assert_response :success
      assert_select ".allocations .planned-items .item-label", text: "W1"
      assert_select ".allocations .planned-items .item-label", text: "W2"
      assert_select ".allocations .planned-items .item-label", text: "W3", count: 0
      assert_select ".allocations .planned-items .is-done .item-label", "W1"

      assert_select "section[aria-labelledby=done-outside-plan] .item-label", text: "W4"
      assert_select "section[aria-labelledby=done-outside-plan] .item-label", text: "W5"
      assert_select "section[aria-labelledby=done-outside-plan] .item-label", text: "W1", count: 0
      assert_select "section[aria-labelledby=done-outside-plan] .item-course", text: "Economics", count: 2
    end
  end

  private
    def count_queries
      count = 0
      callback = lambda do |_name, _start, _finish, _id, payload|
        count += 1 unless payload[:name] == "SCHEMA"
      end
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
      count
    end
end
