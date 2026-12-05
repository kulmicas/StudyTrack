# "Re-plan today": what changed and roughly how much time is left. Becomes an agent turn that
# re-sizes the rest of today from now; the owner keeps adjusting in the same chat
# (DECISIONS: "Planning").
class ReplanRequest
  include ActiveModel::Model
  include ActiveModel::Attributes

  REASONS = {
    "lost_time" => "Lost time", "low_energy" => "Low energy",
    "something_came_up" => "Something came up", "ahead_of_plan" => "Ahead of plan"
  }.freeze
  # A rough amount, never an exact limit. Blank means "not sure": the assistant keeps roughly the
  # planned remaining time unless the reasons say otherwise.
  TIME_LEFT = {
    "hour" => "About an hour", "couple" => "A couple of hours", "most" => "Most of the day"
  }.freeze

  attribute :time_left, :string
  attribute :note, :string
  attribute :reasons, default: -> { [] }

  validates :time_left, inclusion: { in: TIME_LEFT.keys, message: "is not one of the choices" }, allow_nil: true
  validates :note, length: { maximum: 1000 }
  validate :known_reasons

  def initialize(owner:, now: Time.current, **attributes)
    @study_day = StudyDay.new(owner)
    @now = now
    super(**attributes)
    self.reasons = Array(reasons).compact_blank.map(&:to_s).uniq
    self.note = note.to_s.strip.presence
    self.time_left = time_left.presence
  end

  def self.date_of(turn)
    value = turn.view_context["replan_date"]
    Date.iso8601(value) if value.is_a?(String)
  rescue Date::Error
    nil
  end

  def date = @study_day.date_at(@now)
  def reason_labels = reasons.filter_map { |key| REASONS[key] }
  def time_left_label = TIME_LEFT[time_left]

  def message
    header = [ "Re-plan the rest of today", time_left_label&.downcase&.then { |label| "#{label} left" },
      reason_labels.join(", ").presence ].compact.join(" · ")
    [ header, note ].compact.join("\n\n")
  end

  def view_context
    { view: "today", mode: "replan", replan_date: date.iso8601, time_left: time_left_label, reasons: reason_labels, note:,
      today_revision: DayPlan.for_date(date).revision }
  end

  private
    def known_reasons
      errors.add(:reasons, "include an unknown choice") unless (reasons - REASONS.keys).empty?
    end
end
