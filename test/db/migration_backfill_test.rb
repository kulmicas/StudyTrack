require "test_helper"
require Rails.root.join("db/migrate/20261129140000_create_coursework_records")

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
end
