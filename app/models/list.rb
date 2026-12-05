class List < ApplicationRecord
  DISPLAYS = %w[grid checklist counter slider stages].freeze

  belongs_to :course
  has_many :items, -> { order(:position, :id) }, dependent: :restrict_with_exception

  enum :display, DISPLAYS.index_with(&:itself), default: :checklist, validate: true

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where(archived_at: nil) }
end
