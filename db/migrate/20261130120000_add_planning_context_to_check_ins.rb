# The check-in collects context the planner can use (DECISIONS: "Check-in and planning"): what got in
# the way, tomorrow's fixed events or window, the time available, and what matters most.
class AddPlanningContextToCheckIns < ActiveRecord::Migration[8.1]
  def change
    change_table :check_ins, bulk: true do |t|
      t.json :obstacles, null: false, default: []
      t.text :tomorrow_constraints
      t.integer :tomorrow_available_minutes
      t.references :tomorrow_focus_course, foreign_key: { to_table: :courses, on_delete: :nullify }
      t.references :tomorrow_focus_commitment, foreign_key: { to_table: :commitments, on_delete: :nullify }
      t.check_constraint "tomorrow_available_minutes IS NULL OR tomorrow_available_minutes BETWEEN 0 AND 1440",
        name: "valid_tomorrow_available_minutes"
    end
  end
end
