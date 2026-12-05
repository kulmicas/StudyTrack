class Allocation < ApplicationRecord
  belongs_to :course

  validates :study_date, presence: true, uniqueness: { scope: :course_id }
  validates :minutes, numericality: { only_integer: true, in: 0..1440 }
end
