require "test_helper"

class EarlySubmissionTest < ActionDispatch::IntegrationTest
  test "an early submission resolves its linked row and counts once for each gate" do
    owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    date = StudyDay.new(owner).date_at
    course = Course.create!(name: "Engineering", color: "#638278")
    list = course.lists.create!(name: "Tutorial 3")
    submission = course.commitments.create!(title: "Submit tutorial 3", due_on: date + 2,
      due_time: "18:00", due_timezone: "Europe/London", kind: "submission")
    item = list.items.create!(label: "Tutorial 3 submitted", commitment: submission, completion_via_commitment: true)
    list.items.create!(label: "Attach calculations", commitment: submission)
    list.items.create!(label: "Check the diagram", commitment: submission)
    gates = %w[Exam Workshop].map { |title| course.commitments.create!(title:, kind: "gate", due_on: date + 20) }
    gates.each do |gate|
      Ops::LinkCommitmentEvidence.call(actor: "owner", commitment_id: gate.id, submission_id: submission.id)
      Ops::LinkCommitmentEvidence.call(actor: "owner", commitment_id: gate.id, item_id: item.id)
    end

    get root_path
    assert_select "button", "Submitted"
    2.times do
      patch commitment_outcome_path(submission), params: { outcome: "met" }, headers: { "HTTP_REFERER" => root_url }
    end
    assert_equal "met", submission.reload.outcome
    assert_equal 1, Event.where(entity_type: "Commitment", entity_id: submission.id).count
    assert item.reload.done?
    assert_empty list.items.where.not(done_on: nil)
    gates.each do |gate|
      assert_equal 1, gate.evidence_links.count
      assert_equal 1, gate.completed_evidence_count
      assert_nil gate.reload.outcome
    end
    get course_path(course)
    assert_select ".item-checklist .is-done", count: 1
    assert_select ".commitments", /Submitted/
    get progress_path
    assert_select ".commitment-review", /Submit tutorial 3/
  end

  test "the source cutoff governs overdue status independently of rollover" do
    owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    day = StudyDay.new(owner)
    course = Course.create!(name: "Engineering", color: "#638278")
    task = course.commitments.create!(title: "Upload report", due_on: Date.new(2026, 11, 28),
      due_time: "23:00", due_timezone: "America/New_York", kind: "submission")

    travel_to(Time.utc(2026, 11, 29, 3, 59)) do
      assert_not task.overdue?(day)
      assert_raises(Ops::Command::Rejected) do
        Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: task.id, outcome: "missed")
      end
    end
    travel_to(Time.utc(2026, 11, 29, 4)) do
      assert_equal "Overdue · outcome unknown", task.reload.status_label(day)
      assert_nil task.outcome
      Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: task.id, outcome: "missed")
      assert_equal "Missed", task.reload.status_label(day)
    end
  end
end
