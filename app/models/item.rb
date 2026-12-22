class Item < ApplicationRecord
  SOURCES = %w[material commitment owner legacy].freeze
  DURATION = /\b\d+\s*(?:min|h|hours?)\b/i
  FUZZY = /\A(?:understand|learn|know|study|review|work on|make progress|get better|practice)\b/i

  belongs_to :list
  belongs_to :commitment, optional: true
  has_many :commitment_evidences, dependent: :restrict_with_exception
  has_many :progress_marks, -> { order(:on, :id) }, dependent: :destroy

  normalizes :label, :source_ref, with: ->(label) { label.strip }

  # Callers pass the owner's study date so validation matches the date they stamp.
  attr_accessor :study_date

  validates :label, presence: true, uniqueness: { scope: :list_id }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :source, inclusion: { in: SOURCES }
  validates :source_ref, presence: true, length: { maximum: 240 }, unless: -> { source == "legacy" }
  validate :commitment_belongs_to_course
  validate :single_completion_fact
  validate :done_on_not_in_future

  scope :open, -> {
    resolved = Item.where(completion_via_commitment: true,
      commitment_id: Commitment.where.not(outcome: nil).select(:id)).select(:id)
    where(done_on: nil, archived_at: nil).where.not(id: resolved)
  }
  scope :done, -> { where.not(done_on: nil) }
  scope :planned_on, ->(date) { where(planned_on: date, archived_at: nil) }

  # Two labels that differ only in case or spacing name the same work.
  def self.comparable_label(label) = label.to_s.squish.downcase

  def done?
    return commitment&.outcome == "met" if completion_via_commitment?

    done_on.present?
  end

  def completion_date(study_day)
    return done_on unless completion_via_commitment?
    return unless done? && commitment.resolved_at

    study_day.date_at(commitment.resolved_at)
  end

  def sourced?
    source.in?(SOURCES - [ "legacy" ]) && source_ref.present?
  end

  def checkable_label?
    text = [ label, title ].compact.join(" ")
    !text.match?(DURATION) && (!text.match?(FUZZY) || text.match?(/\d/))
  end

  private
    def single_completion_fact
      return unless completion_via_commitment?

      unless commitment && commitment.kind != "gate"
        errors.add(:commitment, "must be a hand-in or task for shared completion")
      end
      errors.add(:done_on, "belongs on the commitment") if done_on
    end

    def commitment_belongs_to_course
      return if commitment.nil? || list.nil?

      errors.add(:commitment, "must belong to the same course") unless commitment.course_id == list.course_id
    end

    def done_on_not_in_future
      errors.add(:done_on, "cannot be in the future") if done_on && done_on > (study_date || Date.current)
    end
end
