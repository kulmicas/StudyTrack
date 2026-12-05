class ProgressMark < ApplicationRecord
  belongs_to :item

  validates :on, presence: true
  validates :percent, numericality: { only_integer: true, in: 0..100 }
  validates :actor, presence: true

  # The latest mark for every item in one query, ordered by study date then id.
  scope :latest_per_item, -> {
    where(<<~SQL.squish)
      NOT EXISTS (
        SELECT 1 FROM progress_marks newer
        WHERE newer.item_id = progress_marks.item_id
          AND (newer."on" > progress_marks."on" OR (newer."on" = progress_marks."on" AND newer.id > progress_marks.id))
      )
    SQL
  }
end
