require "test_helper"

class CourseworkOperationsTest < ActiveSupport::TestCase
  setup do
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#638278")
    @today = Date.current
  end

  test "archiving a course needs the owner, an integration or a confirmed request, and keeps its first date" do
    assert_raises(Ops::Command::Rejected) do
      Ops::SetCourseArchived.call(actor: "agent:test-model", course_id: @course.id, archived: true)
    end
    assert_nil @course.reload.archived_at

    Ops::SetCourseArchived.call(actor: "agent:test-model", course_id: @course.id, archived: true, confirmed: true)
    archived_at = @course.reload.archived_at
    travel 1.hour
    assert_no_difference "Event.count" do
      Ops::SetCourseArchived.call(actor: "client:muse", course_id: @course.id, archived: true)
    end
    assert_equal archived_at, @course.reload.archived_at

    Ops::SetCourseArchived.call(actor: "owner", course_id: @course.id, archived: false)
    assert_nil @course.reload.archived_at
  end

  test "creating a course creates and audits its Loose list" do
    course = nil
    assert_difference({ "Course.count" => 1, "List.count" => 1, "Event.count" => 2 }) do
      course = Ops::UpsertCourse.call(actor: "agent:test-model", name: "Physics", color: "#334499")
    end

    assert_equal "Loose", course.lists.sole.name
    events = Event.where(entity_type: %w[Course List]).order(:id).last(2)
    assert_equal %w[Course List], events.map(&:entity_type)
    assert_equal [ "agent:test-model" ], events.map(&:actor).uniq
  end

  test "creating a course without a color picks an unused palette color" do
    first = Ops::UpsertCourse.call(actor: "agent:test-model", name: "Physics")
    second = Ops::UpsertCourse.call(actor: "agent:test-model", name: "Biology")

    assert_includes CoursePalette::SLOTS.values, first.color
    assert_includes CoursePalette::SLOTS.values, second.color
    assert_not_equal first.color, second.color

    assert_raises(ActiveRecord::RecordInvalid) do
      Ops::UpsertCourse.call(actor: "agent:test-model", name: "Broken", color: "not-a-hex")
    end
  end

  test "upserting a list creates its items and audits every write" do
    list = nil
    assert_difference({ "List.count" => 1, "Item.count" => 3, "Event.count" => 4 }) do
      list = Ops::UpsertList.call(actor: "agent:test-model", course_id: @course.id,
        name: "Textbook sections", display: "grid", done_means: "Read and summarize",
        target_on: @today + 14, items: [
          { label: "1.1", title: "Scarcity", group_label: "1", source: "material", source_ref: "Textbook §1.1" },
          { label: "1.2", title: "Opportunity cost", group_label: "1", source: "material", source_ref: "Textbook §1.2" },
          { label: "2.1", title: "Demand", group_label: "2", source: "material", source_ref: "Textbook §2.1" }
        ])
    end

    assert_equal "grid", list.display
    assert_equal "Read and summarize", list.done_means
    assert_equal @today + 14, list.target_on
    assert_equal %w[1.1 1.2 2.1], list.items.pluck(:label)
    assert_equal 1, list.position
    assert_equal [ "Loose", "Textbook sections" ], @course.lists.pluck(:name)
    assert_equal "agent:test-model", Event.where(op: "upsert_list").last.actor
  end

  test "upserting a list archives missing open items but never done items" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" }, { label: "P3" } ])
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ], done_on: @today, today: @today)

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id, name: "Problems",
      items: [ { label: "P2", title: "Still open" }, { label: "P4" } ])

    assert_equal @today, list.items.find_by!(label: "P1").done_on
    assert_nil list.items.find_by!(label: "P1").archived_at
    assert_nil list.items.find_by!(label: "P2").archived_at
    assert_equal "Still open", list.items.find_by!(label: "P2").title
    assert_not_nil list.items.find_by!(label: "P3").archived_at
    assert_equal "P4", list.items.find_by!(label: "P4").label
    assert_nil list.items.find_by!(label: "P4").archived_at
  end

  test "upserting archives omitted open items and restores a returning label" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id, name: "Problems",
      items: [ { label: "P1" } ])
    archived = list.items.find_by!(label: "P2")
    assert_not_nil archived.archived_at

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2", title: "Back" } ])
    assert_nil archived.reload.archived_at
    assert_equal "Back", archived.title
  end

  test "a display-only edit leaves the items untouched" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id,
      name: "Renamed", display: "grid")

    assert_equal "Renamed", list.reload.name
    assert_equal "grid", list.display
    assert_empty list.items.where.not(archived_at: nil)
  end

  test "an explicitly empty item collection archives every open item" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id, items: [])

    assert list.items.where(archived_at: nil).empty?
  end

  test "items cannot reference a commitment from another course" do
    other = Ops::UpsertCourse.call(actor: "owner", name: "Physics", color: "#334499")
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: other.id,
      title: "Midterm", due_on: @today + 5)

    assert_no_difference [ "List.count", "Item.count", "Event.count" ] do
      assert_raises(Ops::Command::Rejected) do
        Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
          items: [ { label: "P1", commitment_id: commitment.id } ])
      end
    end
  end

  test "duplicate labels are rejected before anything is written" do
    assert_no_difference [ "List.count", "Item.count", "Event.count" ] do
      assert_raises(Ops::Command::Rejected) do
        Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Bad",
          items: [ { label: "A" }, { label: "A" } ])
      end
    end
  end

  test "bare labels create items and updates keep the existing list name" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Bare", items: %w[A B])
    assert_equal %w[A B], list.items.pluck(:label)

    Ops::UpsertList.call(actor: "owner", course_id: @course.id, list_id: list.id, items: %w[A B C])

    assert_equal "Bare", list.reload.name
    assert_equal %w[A B C], list.items.pluck(:label)
  end

  test "marking items sets or clears done_on and refuses unknown labels" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])

    Ops::MarkItems.call(actor: "agent:test-model", list_id: list.id, labels: [ "P1", "P2" ], done_on: @today, today: @today)
    assert_equal [ @today, @today ], list.items.order(:label).pluck(:done_on)
    assert_equal "agent:test-model", Event.where(op: "mark_items").last.actor

    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ], done_on: nil, today: @today)
    assert_nil list.items.find_by!(label: "P1").done_on
    assert_equal @today, list.items.find_by!(label: "P2").done_on

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "missing" ], done_on: @today, today: @today)
      end
    end
  end

  test "an explicit item tick preserves the original completion date" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" } ])
    item = list.items.sole
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ], done_on: @today - 3,
      today: @today - 3)

    assert_no_difference "Event.count" do
      Ops::MarkItems.call(actor: "owner", item_id: item.id, done: true, today: @today)
    end

    assert_equal @today - 3, item.reload.done_on
  end

  test "a repeated tick of a commitment-backed item records the outcome once" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id,
      title: "Problem set 4", due_on: @today + 2, kind: "submission")
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Hand-ins",
      items: [ { label: "PS4", commitment_id: commitment.id, completion_via_commitment: true } ])
    item = list.items.sole
    events = Event.where(entity_type: "Commitment", entity_id: commitment.id).count

    Ops::MarkItems.call(actor: "owner", item_id: item.id, done: true, today: @today)
    assert_equal "met", commitment.reload.outcome
    assert item.reload.done?
    assert_nil item.done_on
    assert_equal events + 1, Event.where(entity_type: "Commitment", entity_id: commitment.id).count

    assert_no_difference "Event.count" do
      Ops::MarkItems.call(actor: "owner", item_id: item.id, done: true, today: @today + 1)
    end

    assert_equal "met", commitment.reload.outcome
    assert_equal events + 1, Event.where(entity_type: "Commitment", entity_id: commitment.id).count
  end

  test "a stale tick cannot revive a commitment recorded as missed" do
    User.create!(id: 1, timezone: "Etc/UTC")
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id,
      title: "Problem set 5", due_on: @today - 1, kind: "submission")
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Hand-ins",
      items: [ { label: "PS5", commitment_id: commitment.id, completion_via_commitment: true } ])
    item = list.items.sole
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome: "missed")

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::MarkItems.call(actor: "owner", item_id: item.id, done: true, today: @today)
      end
    end

    assert_equal "missed", commitment.reload.outcome
    assert_not item.reload.done?
  end

  test "an explicit tick for an archived item is rejected" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" } ])
    item = list.items.sole
    item.update!(archived_at: Time.current)

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::MarkItems.call(actor: "owner", item_id: item.id, done: true, today: @today)
      end
    end

    assert_nil item.reload.done_on
  end

  test "an explicit item untick clears completion" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" } ])
    item = list.items.sole
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ], done_on: @today,
      today: @today)

    Ops::MarkItems.call(actor: "owner", item_id: item.id, done: false, today: @today)

    assert_nil item.reload.done_on
  end

  test "a malformed completion date is rejected before any history is cleared" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ], done_on: @today - 1,
      today: @today)

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1", "P2" ],
          done_on: "tomorrow", today: @today)
      end
    end

    assert_equal @today - 1, list.items.find_by!(label: "P1").done_on
    assert_nil list.items.find_by!(label: "P2").done_on
  end

  test "done_on in the future rejects the whole mark set" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" }, { label: "P2" } ])

    assert_raises(ActiveRecord::RecordInvalid) do
      Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1", "P2" ], done_on: @today + 1, today: @today)
    end
    assert_equal [ nil, nil ], list.items.pluck(:done_on)
  end

  test "marking accepts the owner's study date even when it is the next calendar day" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Problems",
      items: [ { label: "P1" } ])

    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "P1" ],
      done_on: @today + 1, today: @today + 1)

    assert_equal @today + 1, list.items.find_by!(label: "P1").done_on
  end

  test "agent rejects unsourced and fuzzy items before saving the list" do
    [ { label: "Problem 1" }, { label: "Study for 40 min", source: "owner", source_ref: "Owner message" } ].each do |item|
      assert_no_difference [ "List.count", "Item.count", "Event.count" ] do
        assert_raises(Ops::Command::Rejected) do
          Ops::UpsertList.call(actor: "agent:test", course_id: @course.id, name: "Work", items: [ item ])
        end
      end
    end
  end

  test "dropping a commitment needs owner context or explicit confirmation" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id,
      title: "Optional talk", due_on: @today + 3)

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::SetCommitmentOutcome.call(actor: "agent:test-model", commitment_id: commitment.id,
          outcome: "dropped")
      end
    end
    assert_nil commitment.reload.outcome

    Ops::SetCommitmentOutcome.call(actor: "agent:test-model", commitment_id: commitment.id,
      outcome: "dropped", confirmed: true)
    assert_equal "dropped", commitment.reload.outcome
  end

  test "upserting a commitment through an agent cannot drop it without confirmation" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id,
      title: "Optional talk", due_on: @today + 3)

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::UpsertCommitment.call(actor: "agent:test-model", course_id: @course.id,
          commitment_id: commitment.id, title: "Optional talk", due_on: @today + 3,
          outcome: "dropped")
      end
    end
    assert_nil commitment.reload.outcome

    Ops::UpsertCommitment.call(actor: "agent:test-model", course_id: @course.id,
      commitment_id: commitment.id, title: "Optional talk", due_on: @today + 3,
      outcome: "dropped", confirmed: true)
    assert_equal "dropped", commitment.reload.outcome
  end

  test "the owner can drop a commitment directly" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id,
      title: "Optional talk", due_on: @today + 3)

    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome: "dropped")

    assert_equal "dropped", commitment.reload.outcome
  end

  test "commitments are upserted and their outcome is recorded separately" do
    commitment = nil
    assert_difference({ "Commitment.count" => 1, "Event.count" => 1 }) do
      commitment = Ops::UpsertCommitment.call(actor: "agent:test-model", course_id: @course.id,
        title: "Problem set 4", due_on: @today + 3, due_time: "18:00", note: "Submit online")
    end
    assert_equal "18:00", commitment.due_time
    assert_nil commitment.outcome

    Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, commitment_id: commitment.id,
      title: "Problem set 4", due_on: @today + 4)
    assert_equal @today + 4, commitment.reload.due_on
    assert_equal "Problem set 4", Event.last.after["title"]

    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome: "met")
    assert_equal "met", commitment.reload.outcome
    assert_equal "set_commitment_outcome", Event.last.op

    assert_raises(ActiveRecord::RecordInvalid) do
      Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id, outcome: "maybe")
    end
    assert_equal "met", commitment.reload.outcome
  end
end
