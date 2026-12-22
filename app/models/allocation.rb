class Allocation < ApplicationRecord
  belongs_to :course
  # The deadline this time is for, when there is one.
  belongs_to :commitment, optional: true

  validates :study_date, presence: true, uniqueness: { scope: :course_id }
  validates :minutes, numericality: { only_integer: true, in: 0..1440 }
  validate :commitment_belongs_to_course

  private
    def commitment_belongs_to_course
      return if commitment_id.nil? || !will_save_change_to_commitment_id? && !will_save_change_to_course_id?

      errors.add(:commitment, "must be a deadline of the same course") unless commitment&.course_id == course_id
    end
end
