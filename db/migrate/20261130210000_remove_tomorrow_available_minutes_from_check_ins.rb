# The check-in sizes tomorrow from the load (light / medium / hard) alone. Exact amounts go in
# the notes or the follow-up chat (DECISIONS: "Planning").
class RemoveTomorrowAvailableMinutesFromCheckIns < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :check_ins, "tomorrow_available_minutes IS NULL OR tomorrow_available_minutes BETWEEN 0 AND 1440",
      name: "valid_tomorrow_available_minutes"
    remove_column :check_ins, :tomorrow_available_minutes, :integer
  end
end
