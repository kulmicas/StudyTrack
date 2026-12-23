class Commitment < ApplicationRecord
  OUTCOMES = %w[met missed dropped].freeze

  KINDS = %w[task submission exam gate].freeze

  belongs_to :course
  has_many :items, dependent: :nullify
  has_many :allocations, dependent: :nullify

  has_many :evidence_links, class_name: "CommitmentEvidence", dependent: :restrict_with_exception
  has_many :qualifications, class_name: "CommitmentEvidence", foreign_key: :submission_id, dependent: :restrict_with_exception

  normalizes :title, with: ->(title) { title.strip }
  normalizes :due_time, :due_timezone, :note, :outcome, with: ->(value) { value.presence }

  validates :title, presence: true
  validates :due_on, presence: true
  validates :due_time, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }, allow_nil: true
  validates :outcome, inclusion: { in: OUTCOMES }, allow_nil: true

  validates :kind, inclusion: { in: KINDS }
  validate :valid_due_timezone
  validate :valid_deadline
  validate :kind_keeps_existing_evidence

  scope :upcoming, -> { where(outcome: nil).order(:due_on, :due_time, :id) }

  # The deadline already on record with this title and date, whatever its case or spacing.
  def self.matching(title:, due_on:)
    where(due_on:).find { |commitment| commitment.title.squish.casecmp?(title.to_s.squish) }
  end

  def days_left(today = Date.current)
    (due_on - today).to_i
  end

  def cutoff(study_day)
    zone = due_timezone ? TZInfo::Timezone.get(due_timezone) : study_day.timezone
    date = due_time ? due_on : due_on + 1
    hour, minute = due_time ? due_time.split(":").map(&:to_i) : [ 0, 0 ]
    wall = Time.utc(date.year, date.month, date.day, hour, minute)
    periods = zone.periods_for_local(wall)
    return periods.map { |period| wall - period.observed_utc_offset }.min if periods.any?

    transition = zone.transitions_up_to(wall + 1.day, wall - 1.day).first
    transition&.at&.to_time
  end

  def overdue?(study_day, now: Time.current)
    outcome.nil? && now >= cutoff(study_day)
  end

  def status_label(study_day)
    return "Overdue · outcome unknown" if overdue?(study_day)
    return "Submitted" if outcome == "met" && kind == "submission"
    return "Done" if outcome == "met" && kind == "task"
    return "Taken" if outcome == "met" && kind == "exam"
    return "Eligible" if outcome == "met" && kind == "gate"

    outcome&.capitalize
  end

  def display_days_left(study_day, now: Time.current)
    zone = due_timezone ? TZInfo::Timezone.get(due_timezone) : study_day.timezone
    days_left(zone.to_local(now).to_date)
  end

  def completion_action
    { "submission" => "Submitted", "exam" => "Taken", "gate" => "Confirm eligibility", "task" => "Done" }.fetch(kind)
  end

  def completed_evidence_count
    evidence_links.count(&:completed?)
  end

  def self.by_cutoff(study_day)
    all.to_a.sort_by { |commitment| [ commitment.cutoff(study_day), commitment.id ] }
  end

  private
    def kind_keeps_existing_evidence
      return unless persisted? && will_save_change_to_kind?

      invalid = kind == "gate" ? qualifications.exists? || items.where(completion_via_commitment: true).exists? : evidence_links.exists?
      errors.add(:kind, "must preserve existing evidence and completion links") if invalid
    end

    def valid_due_timezone
      TZInfo::Timezone.get(due_timezone) if due_timezone
    rescue TZInfo::InvalidTimezoneIdentifier
      errors.add(:due_timezone, "must be an IANA timezone")
    end

    def valid_deadline
      return unless due_on && due_time && due_timezone && errors.empty?

      wall = Time.utc(due_on.year, due_on.month, due_on.day, *due_time.split(":").map(&:to_i))
      if TZInfo::Timezone.get(due_timezone).periods_for_local(wall).empty?
        errors.add(:due_time, "does not exist in the source timezone on this date")
      end
    end
end
