class StudySession < ApplicationRecord
  # Past this, a timer was more likely forgotten than studied through.
  LONG = 4.hours

  belongs_to :course

  enum :source, { timer: "timer", manual: "manual" }, validate: true
  validates :started_at, presence: true
  validate :valid_interval
  validate :disjoint_interval

  scope :running, -> { where(ended_at: nil) }
  scope :intersecting, ->(from, to) do
    where("ended_at IS NULL OR ended_at > ?", from).where("started_at < ?", to)
  end

  def running?
    ended_at.nil?
  end

  def long?
    (ended_at || Time.current) - started_at >= LONG
  end

  private
    def valid_interval
      return if started_at.nil?

      if ended_at && ended_at <= started_at
        errors.add(:ended_at, "must be after the start")
      elsif running? && !timer?
        errors.add(:ended_at, "is required for manual sessions")
      end
    end

    def disjoint_interval
      return if started_at.nil? || errors.any?

      others = self.class.where.not(id: id).where("ended_at IS NULL OR ended_at > ?", started_at)
      others = others.where("started_at < ?", ended_at) if ended_at
      errors.add(:base, "Study sessions cannot overlap") if others.exists?
    end
end
