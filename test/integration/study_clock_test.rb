require "test_helper"

class StudyClockTest < ActionDispatch::IntegrationTest
  CONTROLLER = Rails.root.join("app/javascript/controllers/study_clock_controller.js")

  setup do
    Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#638278" } ])
    @math = Course.find_by!(name: "Math")
  end

  test "the page ships the server clock values the running timer needs" do
    travel_to(Time.utc(2026, 11, 29, 8)) do
      post timers_path, params: { course_id: @math.id }
      follow_redirect!

      assert_select "[data-controller='study-clock']" do |elements|
        clock = elements.first
        assert_in_delta (Time.current.to_f * 1000), clock["data-study-clock-server-now-value"].to_f, 1000
        assert_in_delta (Time.current.to_f * 1000), clock["data-study-clock-started-at-value"].to_f, 1000
        assert clock["data-study-clock-rollover-value"].present?
      end
    end
  end

  test "the elapsed clock counts from when the server value was rendered" do
    source = CONTROLLER.read

    # The server timestamp applies when the response (or Turbo-fetched body)
    # arrived, not when Stimulus happened to connect. Both Navigation Timing
    # and performance.now() share performance.timeOrigin.
    assert_match(/getEntriesByType\(["']navigation["']\)/, source)
    assert_includes source, "turbo:before-render"
    assert_includes source, "performance.now()"
    assert_not_includes source, "Date.now()"
  end
end
