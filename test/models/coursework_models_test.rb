require "test_helper"

class CourseworkModelsTest < ActiveSupport::TestCase
  setup do
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#638278")
    @list = @course.lists.sole
  end

  test "a course starts with a built-in Loose checklist" do
    assert_equal "Loose", @list.name
    assert_equal "checklist", @list.display
    assert_nil @list.archived_at
  end

  test "lists validate their display and position" do
    list = @course.lists.new(name: "Reading", display: "grid")
    assert list.valid?

    list.display = "heatmap"
    assert_not list.valid?
    assert_includes list.errors[:display], "is not included in the list"

    list.display = "checklist"
    list.position = -1
    assert_not list.valid?
  end

  test "item labels are unique inside a list and may repeat across lists" do
    other = @course.lists.create!(name: "Exercises", position: 1)
    @list.items.create!(label: "1.1")
    duplicate = @list.items.new(label: "1.1")
    assert_not duplicate.valid?

    assert other.items.new(label: "1.1").valid?

    assert_raises(ActiveRecord::RecordNotUnique) do
      Item.insert!({ list_id: @list.id, label: "1.1", position: 1 })
    end
  end

  test "done_on cannot be in the future" do
    item = @list.items.new(label: "1.2", done_on: Date.current)
    assert item.valid?

    item.done_on = Date.current + 1
    assert_not item.valid?
    assert_includes item.errors[:done_on], "cannot be in the future"
  end

  test "done_on uses the owner's supplied study date" do
    item = @list.items.new(label: "1.3", done_on: Date.current + 1)
    assert_not item.valid?

    item.study_date = Date.current + 1
    assert item.valid?

    item.study_date = Date.current
    assert_not item.valid?
  end

  test "items may only reference commitments from their course" do
    other = Ops::UpsertCourse.call(actor: "owner", name: "Physics", color: "#334499")
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: other.id,
      title: "Midterm", due_on: Date.current + 5)

    item = @list.items.new(label: "1.4", commitment: commitment)

    assert_not item.valid?
    assert_includes item.errors[:commitment], "must belong to the same course"
  end

  test "progress marks are whole percentages with an author" do
    item = @list.items.create!(label: "Essay")
    mark = item.progress_marks.new(on: Date.current, percent: 40, actor: "owner")
    assert mark.valid?

    mark.percent = 101
    assert_not mark.valid?
    mark.percent = 40
    mark.actor = nil
    assert_not mark.valid?
  end

  test "commitments validate time, outcome and title" do
    commitment = @course.commitments.new(title: "Midterm", due_on: Date.current + 10, due_time: "09:30")
    assert commitment.valid?

    commitment.due_time = "9:30"
    assert_not commitment.valid?
    commitment.due_time = "24:00"
    assert_not commitment.valid?
    commitment.due_time = nil
    commitment.outcome = "pending"
    assert_not commitment.valid?
    commitment.outcome = "met"
    assert commitment.valid?
    commitment.title = " "
    assert_not commitment.valid?
  end

  test "blank commitment options normalize to nil" do
    commitment = @course.commitments.new(title: "Gate", due_on: Date.current,
      due_time: "", outcome: "", note: "")

    assert_nil commitment.due_time
    assert_nil commitment.outcome
    assert_nil commitment.note
    assert commitment.valid?
  end

  test "the database rejects invalid displays, percentages and outcomes" do
    assert_raises(ActiveRecord::StatementInvalid) do
      List.insert!({ course_id: @course.id, name: "Bad", display: "heatmap", position: 9 })
    end

    item = @list.items.create!(label: "Problems")
    assert_raises(ActiveRecord::StatementInvalid) do
      ProgressMark.insert!({ item_id: item.id, on: Date.current, percent: 140, actor: "owner" })
    end

    assert_raises(ActiveRecord::StatementInvalid) do
      Commitment.insert!({ course_id: @course.id, title: "Gate", due_on: Date.current, outcome: "unknown" })
    end

    connection = ApplicationRecord.connection
    assert_raises(ActiveRecord::StatementInvalid) do
      connection.execute("INSERT INTO lists (course_id, name, display, position, created_at, updated_at) " \
        "VALUES (#{@course.id}, 'Negative', 'checklist', -1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)")
    end
    assert_raises(ActiveRecord::StatementInvalid) do
      connection.execute("INSERT INTO lists (course_id, name, display, position, created_at, updated_at) " \
        "VALUES (#{@course.id}, 'Fractional', 'checklist', 1.5, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)")
    end
    assert_raises(ActiveRecord::StatementInvalid) do
      connection.execute("INSERT INTO items (list_id, label, position, created_at, updated_at) " \
        "VALUES (#{@list.id}, 'Negative', -1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)")
    end
    assert_raises(ActiveRecord::StatementInvalid) do
      connection.execute("INSERT INTO items (list_id, label, position, created_at, updated_at) " \
        "VALUES (#{@list.id}, 'Fractional', 0.5, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)")
    end
  end
end
