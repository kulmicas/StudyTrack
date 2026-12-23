# How much time the owner means to give a course in a normal week. Optional.
class AddWeeklyMinutesToCourses < ActiveRecord::Migration[8.1]
  def change
    add_column :courses, :weekly_minutes, :integer
  end
end
