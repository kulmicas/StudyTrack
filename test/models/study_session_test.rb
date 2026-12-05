require "test_helper"

class StudySessionTest < ActiveSupport::TestCase
  setup do
    @course = Course.create!(name: "Physics", color: "#6a729f")
    @other_course = Course.create!(name: "History", color: "#a08665")
    @time = Time.utc(2026, 11, 28, 8)
  end

  test "completed intervals may touch and cannot overlap even across courses" do
    StudySession.create!(course: @course, source: :manual, started_at: @time, ended_at: @time + 1.hour)

    assert interval(@time - 1.hour, @time).valid?
    assert interval(@time + 1.hour, @time + 2.hours).valid?
    assert_not interval(@time + 30.minutes, @time + 2.hours).valid?
    assert_not interval(@time - 1.hour, @time + 2.hours).valid?
    assert_not interval(@time, @time).valid?
    assert_not interval(@time, nil).valid?
  end

  test "a running timer blocks completed intervals that extend past its start" do
    StudySession.create!(course: @course, source: :timer, started_at: @time)

    assert interval(@time - 20.minutes, @time).valid?
    assert_not interval(@time - 20.minutes, @time + 20.minutes).valid?
    assert_not interval(@time + 1.second, @time + 1.minute).valid?
  end

  test "the database also rejects a second running timer" do
    StudySession.create!(course: @course, source: :timer, started_at: @time)

    assert_raises(ActiveRecord::RecordNotUnique) do
      StudySession.insert!({ course_id: @other_course.id, source: "timer", started_at: @time })
    end
  end

  private
    def interval(started_at, ended_at)
      StudySession.new(course: @other_course, source: :manual, started_at: started_at, ended_at: ended_at)
    end
end
