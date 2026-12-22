require "test_helper"

class CourseIntakesTest < ActionDispatch::IntegrationTest
  setup do
    @owner = Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Europe/Helsinki" },
      courses: [ { name: "Linear Algebra", color: "#e85d6a" }, { name: "Physics", color: "#4664d9" } ])
    @owner.update!(ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Course.find_by!(name: "Linear Algebra")
    @due = (StudyDay.new(@owner).date_at + 5).iso8601
    @source = "Problem Set 4 due #{@due}. Complete Q1–Q4."
  end

  test "owner can preview, apply, retry, and undo the grouped import" do
    get course_path(@course)
    assert_select "a[href=?]", intake_course_path(@course), "Import syllabus"
    get intake_course_path(@course)
    assert_select "textarea[name=intake_text]"

    token = preview_token
    assert_difference [ "Commitment.count", "Item.count", "Event.course_intakes.count" ], 1 do
      post intake_course_path(@course), params: { preview_token: token, actor: "agent:spoofed" }
    end
    assert_redirected_to course_path(@course)
    anchor = Event.course_intakes.sole
    assert_equal "owner", anchor.actor
    assert_equal @course.id, anchor.entity_id
    assert_equal Commitment.sole, Item.sole.commitment

    follow_redirect!
    assert_select "form[action=?] button", undo_agent_chat_path(anchor), "Undo import"
    assert_no_difference [ "Commitment.count", "Item.count", "Event.count" ] do
      post intake_course_path(@course), params: { preview_token: token }
    end
    assert_redirected_to course_path(@course)

    assert_difference [ "Commitment.count", "Item.count" ], -1 do
      post undo_agent_chat_path(anchor), params: { return_to: "course" },
        headers: { "Referer" => root_url }
    end
    assert_redirected_to course_path(@course)
    assert_equal "owner", anchor.reload.reversal.actor

    assert_no_difference "Event.count" do
      post undo_agent_chat_path(anchor), params: { return_to: "course" }
    end
    assert_redirected_to course_path(@course)
    follow_redirect!
    assert_select "[role=alert]", "This change was already undone."
    assert_select "button", text: "Undo import", count: 0
  end

  test "tampered, mismatched, and expired previews cannot be applied" do
    token = preview_token
    other_course = Course.find_by!(name: "Physics")
    verifier = Rails.application.message_verifier("course-intake-preview")
    proposal = verifier.verify(token, purpose: "owner:#{@owner.id}:course:#{@course.id}")
    other_owner_token = verifier.generate(proposal, purpose: "owner:#{@owner.id + 1}:course:#{@course.id}")
    assert_no_difference [ "Commitment.count", "Item.count", "Event.count" ] do
      post intake_course_path(@course), params: { preview_token: "#{token}tampered" }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", /expired or is invalid/

      post intake_course_path(other_course), params: { preview_token: token }
      assert_response :unprocessable_entity

      post intake_course_path(@course), params: { preview_token: other_owner_token }
      assert_response :unprocessable_entity

      travel 31.minutes do
        post intake_course_path(@course), params: { preview_token: token }
        assert_response :unprocessable_entity
      end
    end
  end

  test "importing the same syllabus again adds only what is new" do
    post intake_course_path(@course), params: { preview_token: preview_token }
    commitment = Commitment.sole
    commitment.update!(title: "problem set  4")

    proposal = Agent::CourseIntake::Result.new(
      commitments: [ { title: "Problem Set 4", due_on: @due, kind: "submission" } ],
      items: [ { label: "q1–q4", source: "commitment", source_ref: "Complete Q1–Q4", commitment_title: "Problem Set 4" } ])
    with_stubbed_parser(proposal) { post intake_course_path(@course), params: { intake_text: @source } }
    assert_select "li", text: /Already in this course/, count: 2
    assert_select "input[name=preview_token]", count: 0
    assert_select "p", /there’s nothing to add/

    more = proposal.with(items: proposal.items + [ { label: "Q5", source: "commitment", source_ref: "Complete Q1–Q4",
      commitment_title: "Problem Set 4" } ], left_out: [ "Problem Set 1: 3 Sep 2026 has already passed." ])
    with_stubbed_parser(more) { post intake_course_path(@course), params: { intake_text: @source } }
    assert_select "li", /Problem Set 1: 3 Sep 2026 has already passed/
    assert_no_difference "Commitment.count" do
      assert_difference "Item.count", 1 do
        post intake_course_path(@course), params: { preview_token: css_select("input[name=preview_token]").sole["value"] }
      end
    end
    assert_equal commitment, Item.find_by!(label: "Q5").commitment
  end

  test "unrelated owner events stay ineligible for undo" do
    owner_event = Event.find_by!(entity_type: "Course", entity_id: @course.id, actor: "owner")
    ungrouped_event = Event.create!(actor: "owner", op: "apply_course_intake", entity_type: "Course", entity_id: @course.id)
    [ owner_event, ungrouped_event ].each do |event|
      assert_raises(ActiveRecord::RecordNotFound) do
        Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id)
      end
      post undo_agent_chat_path(event), params: { return_to: "course" }
      assert_response :not_found
    end
    assert Course.exists?(@course.id)
  end

  private
    def preview_token
      proposal = Agent::CourseIntake::Result.new(
        commitments: [ { title: "Problem Set 4", due_on: @due, kind: "submission" } ],
        items: [ { label: "Q1–Q4", source: "commitment", source_ref: "Complete Q1–Q4", commitment_title: "Problem Set 4" } ],
        ambiguities: [ "No lab section listed." ], error: nil
      )

      with_stubbed_parser(proposal) do
        assert_no_difference [ "Commitment.count", "Item.count", "Event.count" ] do
          post intake_course_path(@course), params: { intake_text: @source }
        end
      end
      assert_response :success
      assert_select "h2", "Review suggested entries"
      assert_select "li", /No lab section listed/
      css_select("input[name=preview_token]").sole["value"]
    end

    def with_stubbed_parser(proposal)
      original = Agent::CourseIntake.instance_method(:parse)
      expected_text = @source
      Agent::CourseIntake.define_method(:parse) do |text:|
        raise "Unexpected intake source" unless text == expected_text

        proposal
      end
      yield
    ensure
      Agent::CourseIntake.define_method(:parse, original)
    end
end
