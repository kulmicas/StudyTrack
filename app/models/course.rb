class Course < ApplicationRecord
  has_many :allocations, dependent: :restrict_with_exception
  has_many :study_sessions, dependent: :restrict_with_exception
  has_many :lists, -> { order(:position, :id) }, dependent: :restrict_with_exception
  has_many :commitments, -> { order(:due_on, :id) }, dependent: :restrict_with_exception
  has_many :items, through: :lists

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true
  validates :color, format: { with: /\A#[0-9a-fA-F]{6}\z/, message: "must be a six-digit hex color" }

  scope :active, -> { where(archived_at: nil) }
end
