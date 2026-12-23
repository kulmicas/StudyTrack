class Course < ApplicationRecord
  has_many :allocations, dependent: :restrict_with_exception
  has_many :study_sessions, dependent: :restrict_with_exception
  has_many :lists, -> { order(:position, :id) }, dependent: :restrict_with_exception
  has_many :commitments, -> { order(:due_on, :id) }, dependent: :restrict_with_exception
  has_many :items, through: :lists

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true
  validates :color, format: { with: /\A#[0-9a-fA-F]{6}\z/, message: "must be a six-digit hex color" }

  # What the owner means to give the course in a normal week, or nil.
  validates :weekly_minutes, numericality: { only_integer: true, in: 1..(7 * 24 * 60) }, allow_nil: true

  scope :active, -> { where(archived_at: nil) }

  # Labels in the course's current lists, for telling whether imported work is already there.
  def coursework_labels
    items.merge(List.active).pluck(:label).to_set { |label| Item.comparable_label(label) }
  end
end
