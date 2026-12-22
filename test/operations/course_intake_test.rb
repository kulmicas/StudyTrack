require "test_helper"
require_relative "../support/fake_agent_provider"

class CourseIntakeTest < ActiveSupport::TestCase
  include FakeAgentProvider

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki",
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Organic Chemistry", color: "#0f766e")
    @actor = "agent:deepseek/deepseek-v4-flash"
    @today = StudyDay.new(@owner).date_at
    @due = (@today + 5.days).iso8601
    @source_text = "Syllabus §4: Lab 4 mechanism report due #{@due} 17:00 EET. Complete Lab 4 substitution worksheet."
  end

  test "applies grounded commitments and items atomically, replays idempotently and supports grouped undo" do
    operation_id = SecureRandom.uuid
    args = {
      course_id: @course.id,
      operation_id:,
      source_text: @source_text,
      commitments: [
        { title: "Lab 4 mechanism report", due_on: @due, due_time: "17:00",
          due_timezone: "Europe/Helsinki", kind: "submission", note: "Syllabus §4" }
      ],
      items: [
        { label: "Lab 4 substitution worksheet", source: "material",
          source_ref: "Complete Lab 4 substitution worksheet", due_on: @due,
          commitment_title: "Lab 4 mechanism report" }
      ]
    }

    result = Ops::ApplyCourseIntake.call(actor: @actor, **args)
    assert_equal 1, result.fetch("commitment_ids").size
    assert_equal 1, result.fetch("item_ids").size

    replay = Ops::ApplyCourseIntake.call(actor: @actor, **args)
    assert_equal result, replay
    assert_equal 1, Commitment.count
    assert_equal 1, Item.count
    assert_equal Commitment.sole, Item.sole.commitment

    anchor = Event.find_by!(operation_id:, entity_type: "Course", op: "apply_course_intake")

    # Cross-command reuse of operation_id is rejected
    assert_raises(Ops::Command::Rejected) do
      Ops::ReplanDay.call(
        actor: @actor,
        study_date: @today,
        operation_id:,
        expected_revision: 0,
        entries: [ { course_id: @course.id, minutes: 30 } ]
      )
    end

    # Single grouped undo removes imported items and commitments while keeping the course's existing list
    Ops::UndoAgentEvent.call(actor: "owner", event_id: anchor.id)
    assert_equal 0, Item.count
    assert_equal 0, Commitment.count
    assert_equal 1, @course.lists.count

    assert_raises(Ops::Command::Rejected) do
      Ops::UndoAgentEvent.call(actor: "owner", event_id: anchor.id)
    end
  end

  test "rejects ungrounded source_ref, fuzzy labels, orphan commitment-sourced items, and malformed entries" do
    assert_raises(Ops::Command::Rejected) do
      Ops::ApplyCourseIntake.call(
        actor: @actor,
        course_id: @course.id,
        operation_id: SecureRandom.uuid,
        source_text: @source_text,
        commitments: [ { title: "Midterm", due_on: @due, kind: "task" } ],
        items: [ { label: "Invented drill", source: "material", source_ref: "Fabricated quote not in syllabus" } ]
      )
    end

    assert_raises(Ops::Command::Rejected) do
      Ops::ApplyCourseIntake.call(
        actor: @actor,
        course_id: @course.id,
        operation_id: SecureRandom.uuid,
        source_text: "Review lecture notes",
        items: [ { label: "Review lecture notes", source: "material", source_ref: "Review lecture notes" } ]
      )
    end

    assert_raises(Ops::Command::Rejected) do
      Ops::ApplyCourseIntake.call(
        actor: @actor,
        course_id: @course.id,
        operation_id: SecureRandom.uuid,
        source_text: @source_text,
        items: [ { label: "Lab 4 worksheet", source: "commitment", source_ref: "Lab 4 substitution worksheet" } ]
      )
    end

    assert_raises(Ops::Command::Rejected) do
      Ops::ApplyCourseIntake.call(
        actor: @actor,
        course_id: @course.id,
        operation_id: SecureRandom.uuid,
        source_text: @source_text,
        commitments: [ "not-a-hash" ]
      )
    end

    assert_equal 0, Commitment.count
    assert_equal 0, Item.count
  end

  test "grouped undo refuses when the owner has since completed an imported item" do
    operation_id = SecureRandom.uuid
    Ops::ApplyCourseIntake.call(
      actor: @actor,
      course_id: @course.id,
      operation_id:,
      source_text: @source_text,
      commitments: [ { title: "Lab 5 report", due_on: @due, kind: "submission" } ],
      items: [ { label: "Lab 4 substitution worksheet", source: "material", source_ref: "Lab 4 substitution worksheet" } ]
    )

    Ops::MarkItems.call(actor: "owner", item_id: Item.sole.id, done: true, today: @today)
    anchor = Event.find_by!(operation_id:, entity_type: "Course", op: "apply_course_intake")

    assert_raises(Ops::Command::Rejected) do
      Ops::UndoAgentEvent.call(actor: "owner", event_id: anchor.id)
    end
    assert_equal 1, Item.count
    assert_equal 1, Commitment.count
  end

  test "course intake parser is read-only, wraps untrusted_data, and drops ungrounded items and unknown source enums" do
    pasted = "PS4 Determinants due #{@due} 18:00 EET. Complete Q1-Q4."
    payload_json = {
      commitments: [
        { title: "PS4 Determinants", due_on: @due, due_time: "18:00",
          due_timezone: "Europe/Helsinki", kind: "submission", note: "Week 10 schedule" },
        { title: "Undated hallucination", due_on: nil, kind: "task" },
        { title: "Far future hallucination", due_on: "2035-01-01", kind: "task" },
        { title: "PS1 Vectors", due_on: "2020-01-05", kind: "submission" }
      ],
      items: [
        { label: "PS4 Q1-Q4", source: "commitment", source_ref: "Complete Q1-Q4",
          due_on: @due, commitment_title: "PS4 Determinants" },
        { label: "PS4 q1-q4", source: "material", source_ref: "Complete Q1-Q4", commitment_title: "No such deadline" },
        { label: "PS1 sheet", source: "commitment", source_ref: "Complete Q1-Q4", commitment_title: "PS1 Vectors" },
        { label: "Ungrounded guess", source: "material", source_ref: "Not in pasted text" },
        { label: "Unknown enum item", source: "syllabus_guess", source_ref: "Complete Q1-Q4" }
      ],
      ambiguities: [ "Lab section A vs B not specified in excerpt." ]
    }.to_json

    captured = nil
    handler = ->(payload, _headers) {
      captured = payload
      [ 200, { id: "ci-1", choices: [ { message: { role: "assistant", content: payload_json }, finish_reason: "stop" } ] } ]
    }

    result = nil
    assert_no_difference [ "Event.count", "Commitment.count", "Item.count", "List.count" ] do
      with_fake_provider(handler) do
        result = Agent::CourseIntake.new(@owner, @course).parse(text: pasted)
      end
    end

    assert result.ok?
    assert_nil captured["tools"], "Intake parser must stay read-only with no tools"
    assert_includes captured.fetch("messages").last.fetch("content"), "<untrusted_data>\n#{pasted}\n</untrusted_data>"
    assert_equal 1, result.commitments.size
    assert_equal "PS4 Determinants", result.commitments.first[:title]
    assert_equal 1, result.items.size
    assert_equal "PS4 Q1-Q4", result.items.first[:label]
    assert_equal [ "Lab section A vs B not specified in excerpt." ], result.ambiguities
    assert_equal [
      "Undated hallucination: it has no clear date.",
      "Far future hallucination: 1 Jan 2035 is too far ahead.",
      "PS1 Vectors: 5 Jan 2020 has already passed.",
      "PS1 sheet: its deadline isn’t part of this import.",
      "Ungrounded guess: it couldn’t be matched to your text.",
      "Unknown enum item: it couldn’t be matched to your text.",
      "PS4 q1-q4: it’s listed more than once, so only the first is added."
    ], result.left_out
  end
end
