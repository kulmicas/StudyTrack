require "test_helper"
require Rails.root.join("db/migrate/20261129140000_create_coursework_records")
require Rails.root.join("db/migrate/20261222120000_give_plans_a_purpose")

class CourseworkMigrationBackfillTest < ActiveSupport::TestCase
  test "existing courses receive a Loose checklist from the migration" do
    course = Course.create!(name: "Legacy", color: "#638278")
    assert_empty course.lists

    connection = ApplicationRecord.connection
    connection.execute(CreateCourseworkRecords::BACKFILL_LOOSE_LISTS)
    connection.execute(CreateCourseworkRecords::BACKFILL_LOOSE_LISTS)

    loose = course.lists.sole
    assert_equal "Loose", loose.name
    assert_equal "checklist", loose.display
    assert_equal 0, loose.position
  end

  test "existing plans get back the work they chose, even after it moved to a later day" do
    User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 5)
    course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278")
    item = Ops::UpsertList.call(actor: "owner", course_id: course.id, name: "Chapters", items: [ { label: "Ch 1" } ]).items.sole
    today = StudyDay.new(User.sole).date_at
    [ today, today + 1 ].each do |date|
      Ops::ReplanDay.call(actor: "owner", study_date: date, operation_id: "plan-#{date}", expected_revision: 0,
        entries: [ { course_id: course.id, minutes: 30 } ], item_ids: [ item.id ])
    end
    unlogged = DayPlan.create!(study_date: today + 2)
    DayPlan.update_all(item_ids: [])

    ApplicationRecord.connection.execute(GivePlansAPurpose::BACKFILL_ITEM_IDS)
    assert_equal [ [ item.id ], [ item.id ], [] ], DayPlan.order(:study_date).map(&:item_ids)
    assert_equal unlogged, DayPlan.order(:study_date).last
  end
end
