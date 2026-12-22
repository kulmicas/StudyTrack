# A plan is what the day promised: time per course, the deadline each course serves, the work chosen
# for it, and the one course that matters most. The chosen work now stays with the day that promised
# it. Until now it was read back from the change log once an unfinished item moved to a later day.
class GivePlansAPurpose < ActiveRecord::Migration[8.1]
  BACKFILL_ITEM_IDS = <<~SQL.squish.freeze
    UPDATE day_plans SET item_ids = COALESCE(
      (SELECT json_extract(events.operation_data, '$.result.item_ids') FROM events
        WHERE events.entity_type = 'DayPlan' AND events.entity_id = day_plans.id
        ORDER BY events.id DESC LIMIT 1),
      (SELECT json_group_array(items.id) FROM items
        WHERE items.planned_on = day_plans.study_date AND items.archived_at IS NULL),
      '[]')
  SQL

  def up
    add_reference :allocations, :commitment, foreign_key: { on_delete: :nullify }
    # False once a re-plan gives time to a course whose chosen work is already done: only the new time
    # can keep it then.
    add_column :allocations, :work_decides, :boolean, null: false, default: true
    add_reference :day_plans, :priority_course, foreign_key: { to_table: :courses, on_delete: :nullify }
    add_column :day_plans, :item_ids, :json, null: false, default: []
    # Timezone and rollover settings the owner has since replaced, each with the study date and
    # instant it stopped applying, so past days keep the hours they were recorded with.
    add_column :users, :past_study_days, :json, null: false, default: []

    execute BACKFILL_ITEM_IDS
  end

  def down
    remove_column :users, :past_study_days
    remove_column :day_plans, :item_ids
    remove_reference :day_plans, :priority_course, foreign_key: { to_table: :courses }
    remove_column :allocations, :work_decides
    remove_reference :allocations, :commitment, foreign_key: true
  end
end
