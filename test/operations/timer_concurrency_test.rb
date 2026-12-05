require "test_helper"

class TimerConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "concurrent starts create one running session and one start event" do
    course = Course.create!(name: "Physics", color: "#6a729f")
    ready = Queue.new
    go = Queue.new
    attempts = Array.new(2) do
      Thread.new do
        Rails.application.executor.wrap do
          ready << true
          go.pop
          Ops::StartTimer.call(actor: "owner", course_id: course.id)
          :started
        rescue Ops::Command::Rejected
          :rejected
        end
      end
    end
    attempts.size.times { ready.pop }
    attempts.size.times { go << true }

    assert_equal [ :rejected, :started ], attempts.map(&:value).sort
    sessions = StudySession.running.where(course: course)
    assert_equal 1, sessions.count
    assert_equal 1, Event.where(op: "start_timer", entity_id: sessions.select(:id)).count
  ensure
    if course
      sessions = StudySession.where(course: course)
      Event.where(entity_type: "StudySession", entity_id: sessions.select(:id)).delete_all
      sessions.delete_all
      List.where(course: course).delete_all
      course.reload.destroy!
    end
  end
end
