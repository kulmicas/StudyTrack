require "test_helper"

class RecordedSessionsTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.utc(2026, 10, 14, 15, 0)
    @owner = Ops::SetupOwner.call(actor: "owner", owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Physics", color: "#4664d9" } ])
    @course = Course.sole
  end

  test "the owner adds a session the timer missed" do
    get root_path
    assert_select "a[href=?]", new_study_session_path, "Add a session"
    get new_study_session_path
    assert_select "h1", "Add a study session"
    assert_select "input[name='study_session[ended_at]'][value='2026-10-14T15:00']"

    add started_at: "2026-10-14T09:00", ended_at: "2026-10-14T10:30", note: "Library"
    assert_redirected_to root_path
    session = StudySession.sole
    assert session.manual?
    assert_equal [ 90.minutes, "Library" ], [ session.ended_at - session.started_at, session.note ]
    assert_equal "owner", Event.find_by!(entity_type: "StudySession", op: "add_session").actor
  end

  test "an added session can't overlap, end in the future, be backwards or belong to an archived course" do
    add started_at: "2026-10-14T09:00", ended_at: "2026-10-14T10:00"
    assert_no_difference [ "StudySession.count", "Event.count" ] do
      add started_at: "2026-10-14T09:30", ended_at: "2026-10-14T11:00"
      assert_response :unprocessable_entity
      assert_select "[role=alert]", /cannot overlap/
      assert_select "input[name='study_session[started_at]'][value='2026-10-14T09:30']"
      add started_at: "2026-10-14T14:00", ended_at: "2026-10-14T16:00"
      assert_select "[role=alert]", /future/
      add started_at: "2026-10-14T12:00", ended_at: "2026-10-14T11:00"
      assert_select "[role=alert]", /after the start/
      add started_at: "", ended_at: "2026-10-14T11:00"
      assert_select "[role=alert]", /valid start and end time/
      @course.update!(archived_at: Time.current)
      add started_at: "2026-10-14T12:00", ended_at: "2026-10-14T13:00"
      assert_select "[role=alert]", /active course/
    end
    assert_raises(Ops::Command::Rejected) do
      Ops::AddSession.call(actor: "agent:model", course_id: @course.id, started_at: 2.hours.ago, ended_at: 1.hour.ago)
    end
  end

  test "stopping a forgotten timer opens the session to correct, and a normal one doesn't" do
    session = Ops::StartTimer.call(actor: "owner", course_id: @course.id)
    travel 9.hours + 12.minutes
    get root_path
    assert_select "[data-status-rule=timer_forgotten]", /has run for 9 h 12 min/
    delete timer_path(session)
    assert_redirected_to edit_study_session_path(session)
    follow_redirect!
    assert_select "p", /This session is 9 h 12 min long/

    patch study_session_path(session), params: { study_session: { course_id: @course.id, note: "",
      started_at: "2026-10-14T15:00", ended_at: "2026-10-14T16:00" } }
    assert_equal 1.hour, session.reload.ended_at - session.started_at

    short = Ops::StartTimer.call(actor: "owner", course_id: @course.id)
    travel 50.minutes
    delete timer_path(short)
    assert_redirected_to root_path
  end

  test "a recorded outcome can be undone from Today and from the course" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Lab 2",
      due_on: Date.new(2026, 10, 16), kind: "submission")
    [ root_path, course_path(@course) ].each do |page|
      patch commitment_outcome_path(commitment), params: { outcome: "met" }
      assert_equal "met", commitment.reload.outcome
      get page
      assert_select "form[action=?] button[aria-label=?]", commitment_outcome_path(commitment), "Undo the outcome of Lab 2"
      patch commitment_outcome_path(commitment), params: { outcome: "" }, headers: { "Referer" => root_url }
      assert_equal [ nil, nil ], commitment.reload.values_at(:outcome, :resolved_at)
    end
    patch commitment_outcome_path(commitment)
    assert_response :bad_request
  end

  private
    def add(**attributes)
      post study_sessions_path, params: { study_session: { course_id: @course.id, note: "", **attributes } }
    end
end
