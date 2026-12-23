require "test_helper"

class HandEntryTest < ActionDispatch::IntegrationTest
  setup do
    @owner = Ops::SetupOwner.call(actor: "owner", owner_attributes: { timezone: "Etc/UTC" }, courses: [ { name: "Math", color: "#638278" } ])
    @math = Course.sole
  end

  test "a course is added and edited with weekly hours, without the assistant" do
    get new_course_path
    assert_response :success
    post courses_path, params: { course: { name: "Economics", weekly_hours: "4.5", brief_md: "" } }
    course = Course.find_by!(name: "Economics")
    assert_redirected_to course_path(course)
    assert_equal 270, course.weekly_minutes
    assert_equal "owner", Event.where(entity_type: "Course", entity_id: course.id).sole.actor

    get edit_course_path(course)
    assert_select "input[name='course[weekly_hours]'][value='4.5']"
    patch course_path(course), params: { course: { name: "Economics", weekly_hours: "", brief_md: "Exam only" } }
    assert_nil course.reload.weekly_minutes
    follow_redirect!
    assert_select ".markdown", /Exam only/
  end

  test "a course with a bad name or hours is refused and keeps what was typed" do
    [ [ "", "3" ], [ "Art", "0" ], [ "Art", "nonsense" ], [ "Art", "-2" ], [ "Art", "900" ] ].each do |name, weekly_hours|
      assert_no_difference("Course.count") { post courses_path, params: { course: { name:, weekly_hours:, brief_md: "Kept" } } }
      assert_response :unprocessable_entity
      assert_select "textarea", /Kept/
      assert_select "[role=alert]"
    end
  end

  test "a course is archived and restored from the Courses page" do
    patch archive_course_path(@math), params: { archived: "1" }
    assert_redirected_to courses_path
    follow_redirect!
    assert_select "details a[href='#{course_path(@math)}']", "Math"
    patch archive_course_path(@math), params: { archived: "0" }
    assert_nil @math.reload.archived_at

    Ops::StartTimer.call(actor: "owner", course_id: @math.id)
    patch archive_course_path(@math), params: { archived: "1" }
    assert_redirected_to edit_course_path(@math)
    assert_match(/Stop the course timer/, flash[:alert])
  end

  test "a deadline is added, corrected and deleted" do
    fields = { course_id: @math.id, title: "Final", kind: "exam", due_on: "2027-01-12", due_time: "09:00", note: "Room 3" }
    get new_commitment_path(course_id: @math.id)
    assert_select "select[name='commitment[course_id]'] option[selected]", "Math"
    post commitments_path, params: { commitment: fields }
    assert_redirected_to course_path(@math)
    final = Commitment.sole
    assert_equal [ "exam", "09:00", "Room 3" ], [ final.kind, final.due_time, final.note ]

    post commitments_path, params: { commitment: fields }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", /Math already has “Final” due 12 Jan/

    get edit_commitment_path(final)
    assert_select "input[name='commitment[due_time]'][value='09:00']"
    patch commitment_path(final), params: { commitment: { title: "Final exam", kind: "exam", due_on: "2027-01-13", due_time: "", note: "" } }
    assert_equal [ "Final exam", Date.new(2027, 1, 13), nil, nil ], final.reload.slice(:title, :due_on, :due_time, :note).values

    list = Ops::UpsertList.call(actor: "owner", course_id: @math.id, name: "Past exams", items: [ { label: "2025", commitment_id: final.id } ])
    delete commitment_path(final)
    assert_match(/Coursework is linked/, flash[:alert])
    list.items.sole.update!(commitment_id: nil)
    delete commitment_path(final)
    assert_equal 0, Commitment.count
  end

  test "a deadline without a course, title or real date is refused" do
    [ { course_id: "", title: "X", due_on: "2027-01-12" }, { course_id: @math.id, title: " ", due_on: "2027-01-12" },
      { course_id: @math.id, title: "X", due_on: "" }, { course_id: @math.id, title: "X", due_on: "soon" },
      { course_id: @math.id, title: "X", due_on: "2027-01-12", kind: "party" } ].each do |fields|
      post commitments_path, params: { commitment: { kind: "task", **fields } }
      assert_response :unprocessable_entity
      assert_select "[role=alert]"
    end
    assert_equal 0, Commitment.count
  end

  test "coursework is added one line per item, for a deadline, then extended and trimmed" do
    final = Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "Final", due_on: Date.new(2027, 1, 12), kind: "exam")
    get new_course_list_path(@math)
    assert_response :success
    post course_lists_path(@math), params: { list: { name: "Textbook", done_means: "Read", target_on: "2027-01-05",
      new_items: "Ch 1\r\n\r\n  Ch 2 \r\n", commitment_id: final.id } }
    list = List.find_by!(name: "Textbook")
    assert_redirected_to course_path(@math, anchor: "list_#{list.id}")
    assert_equal [ [ "Ch 1", final.id, "owner" ], [ "Ch 2", final.id, "owner" ] ], list.items.map { |item| [ item.label, item.commitment_id, item.source ] }

    patch list_path(list), params: { list: { name: "Book", done_means: "", target_on: "", new_items: "Ch 3", commitment_id: "" } }
    assert_equal [ "Ch 1", "Ch 2", "Ch 3" ], list.reload.items.map(&:label)
    assert_equal [ "Book", nil ], [ list.name, list.target_on ]

    delete item_path(list.items.first)
    assert_redirected_to edit_list_path(list)
    assert list.items.reload.first.archived_at?
    follow_redirect!
    assert_select "#list-items ~ * li", 2

    post course_lists_path(@math), params: { list: { name: "Twice", new_items: "A\nA", done_means: "", target_on: "", commitment_id: "" } }
    assert_response :unprocessable_entity
    assert_select "textarea", /A\s+A/

    delete list_path(list)
    assert list.reload.archived_at?
  end

  test "Courses shows the week against targets and every course's deadlines" do
    travel_to(Time.utc(2026, 12, 2, 12)) do
      @math.update!(weekly_minutes: 120)
      StudySession.create!(course: @math, started_at: 2.hours.ago, ended_at: 1.hour.ago, source: "manual")
      Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "PS1", due_on: Date.new(2026, 11, 30), kind: "submission")
      Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "Midterm", due_on: Date.new(2026, 12, 9), kind: "exam")
      get courses_path
      assert_select ".courses li", /Math.*Studied today.*1 h.*of 2 h.*Midterm.*7 days.*1 past deadline.*to answer/m
      assert_select "h3", /Next week.*1 due/m
      assert_select "li", /Did you hand in PS1\?/
      assert_select "aside nav[aria-label='Main navigation'] a[aria-current=page]", "Courses"

      get edit_day_plan_path(Date.new(2026, 12, 2))
      assert_select "[data-week-left]", "1 h left this week, 5 days to go"
      get course_path(@math)
      assert_select "section[aria-labelledby=course-standing]", /1 h of 2 h.*1 h to go, 5 days left/m
    end
  end
end
