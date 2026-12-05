require "test_helper"

class ListFactsTest < ActiveSupport::TestCase
  setup do
    @today = Date.current
    @course = Course.create!(name: "Economics", color: "#638278")
    @list = @course.lists.create!(name: "Textbook", display: "grid", position: 1)
  end

  test "facts require an explicit study date" do
    assert_raises(ArgumentError) { ListFacts.new(list: @list) }
  end

  test "counts ignore archived items and count done_on as completion" do
    done = @list.items.create!(label: "1.1", done_on: @today - 2, position: 0)
    @list.items.create!(label: "1.2", position: 1)
    @list.items.create!(label: "1.3", archived_at: Time.current, position: 2)

    facts = ListFacts.new(list: @list, today: @today)

    assert_equal 2, facts.total_count
    assert_equal 1, facts.done_count
    assert_equal 1, facts.remaining_count
    assert_equal done, facts.items.first
  end

  test "done last 14 days fills every day in the window" do
    @list.items.create!(label: "a", done_on: @today, position: 0)
    @list.items.create!(label: "b", done_on: @today, position: 1)
    @list.items.create!(label: "c", done_on: @today - 13, position: 2)
    @list.items.create!(label: "d", done_on: @today - 14, position: 3)

    counts = ListFacts.new(list: @list, today: @today).done_last_14_days

    assert_equal 14, counts.size
    assert_equal @today - 13, counts.keys.first
    assert_equal @today, counts.keys.last
    assert_equal 1, counts.fetch(@today - 13)
    assert_equal 2, counts.fetch(@today)
    assert_equal 0, counts.fetch(@today - 1)
    assert_not_includes counts.keys, @today - 14
  end

  test "needed per day only exists with a target and counts today" do
    assert_nil ListFacts.new(list: @list, today: @today).needed_per_day

    @list.update!(target_on: @today + 4)
    10.times { |index| @list.items.create!(label: "item-#{index}", done_on: (index < 4 ? @today - 1 : nil), position: index) }

    assert_in_delta 1.2, ListFacts.new(list: @list, today: @today).needed_per_day
  end

  test "a finished list needs nothing per day" do
    @list.update!(target_on: @today + 4)
    @list.items.create!(label: "only", done_on: @today, position: 0)

    assert_equal 0.0, ListFacts.new(list: @list, today: @today).needed_per_day
  end

  test "next due is the earliest future due date among open items" do
    @list.items.create!(label: "overdue", due_on: @today - 1, position: 0)
    @list.items.create!(label: "done", due_on: @today + 1, done_on: @today, position: 1)
    later = @list.items.create!(label: "later", due_on: @today + 5, position: 2)
    sooner = @list.items.create!(label: "sooner", due_on: @today + 2, position: 3)
    @list.items.create!(label: "no date", position: 4)

    facts = ListFacts.new(list: @list, today: @today)
    assert_equal sooner, facts.next_due
    assert_not_equal later, facts.next_due
  end

  test "slipped open items are ordered and exclude done, archived and current work" do
    old = @list.items.create!(label: "old", planned_on: @today - 3, position: 0)
    recent = @list.items.create!(label: "recent", planned_on: @today - 1, position: 1)
    @list.items.create!(label: "done", planned_on: @today - 2, done_on: @today, position: 2)
    @list.items.create!(label: "today", planned_on: @today, position: 3)
    @list.items.create!(label: "future", planned_on: @today + 1, position: 4)
    @list.items.create!(label: "archived", planned_on: @today - 4, archived_at: Time.current, position: 5)

    assert_equal [ old, recent ], ListFacts.new(list: @list, today: @today).slipped
  end
end
