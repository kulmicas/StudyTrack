require "test_helper"

class ProgressTest < ActionDispatch::IntegrationTest
  setup do
    Ops::SetupOwner.call(actor: "owner", owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#5b6fd6" }, { name: "Chemistry", color: "#19a7ce" } ])
    @math, @chem = Course.order(:id).to_a
  end

  test "an empty history shows intentional empty states" do
    get progress_path

    assert_select "a[aria-current=page][href='/progress']", text: "Review"
    assert_select "h1[data-review-rule=no_history]"
    assert_select "[data-review-trend-empty]"
    assert_select "[data-controller=chart]", count: 0
    assert_select "[data-review-streak='0']"
    assert_select "section[aria-labelledby=review-balance] p", /No planned or studied time/
    assert_select "section[aria-labelledby=review-grades] p", /No self-grades yet/
    assert_select "section[aria-labelledby=review-commitments]", count: 0
  end

  test "the trend, streak, balance, grades and commitments with a text fallback" do
    travel_to(Time.utc(2026, 11, 30, 12)) do
      (1..10).each do |back|
        date = Date.new(2026, 11, 30) - back
        Ops::ReplanDay.call(actor: "owner", study_date: date, decision: "agree", operation_id: "plan-#{back}",
          expected_revision: 0, entries: [ { course_id: @math.id, minutes: 60 }, { course_id: @chem.id, minutes: 60 } ])
        StudySession.create!(course: @math, started_at: date.to_time(:utc) + 9.hours, ended_at: date.to_time(:utc) + 10.hours, source: "manual")
        chem = back <= 3 ? 60 : 15
        StudySession.create!(course: @chem, started_at: date.to_time(:utc) + 11.hours, ended_at: date.to_time(:utc) + 11.hours + chem.minutes, source: "manual")
      end
      CheckIn.create!(study_date: Date.new(2026, 11, 27), my_rating: 3, created_by: "owner")
      CheckIn.create!(study_date: Date.new(2026, 11, 28), my_rating: 4, my_words: "Finished the problem set.", created_by: "owner")
      Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "PS1", due_on: Date.new(2026, 11, 20))
      get progress_path
    end

    assert_select "h1#review-headline[data-review-rule=streak]", /3 days/
    assert_select "[data-review-detail-rule=behind_course]", /Chemistry got \d+% of its planned time/
    assert_select "[data-review-stat]", 3
    assert_select "[data-review-trend][data-controller=chart][role=img][aria-label*='7-day average']"
    assert_select "table[data-review-weeks] tbody tr", 2
    assert_select "table[data-review-weeks] tbody tr:first-child", /23–29 Nov.*11 h.*14 h.*78%/m
    assert_select "[data-review-streak='3']"
    assert_select "[data-review-share]", 2
    assert_select "[data-review-course]", 2
    assert_select "[data-review-course][data-review-behind]", /Chemistry/
    assert_select "[data-review-grades][data-controller=chart]"
    assert_select "[data-review-notes] li", /Finished the problem set/
    assert_select "[data-review-outcomes]"
    assert_select ".commitment-review", /PS1/
    assert_select "[data-review-days], [data-review-history-chart]", count: 0, message: "no copy of Today's week bars"
  end
end
