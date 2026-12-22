# One owner check-in per study day, including past days. Apart from the self-grade (the owner's own
# record), every answer is context for planning the next day.
class CheckIn < ApplicationRecord
  PLAN_REVIEWS = %w[spot_on too_much too_little wrong_focus].freeze
  LOADS = %w[light medium hard].freeze
  OBSTACLES = {
    "ran_out_of_time" => "Ran out of time", "low_energy" => "Low energy",
    "harder_than_expected" => "Harder than expected", "something_came_up" => "Something came up",
    "avoided_it" => "Avoided it"
  }.freeze
  # plan_review is no longer asked (older records keep it). tomorrow_focus is "course:<id>" or "commitment:<id>".
  # tomorrow_constraints (fixed events or a window) is no longer asked: planning has no times of day.
  # The load (light / medium / hard) is the only sizing answer: a rough intent the assistant
  # interprets. Exact amounts go in the notes or the follow-up chat.
  OWNER_FIELDS = %i[my_rating my_words obstacles tomorrow_load tomorrow_focus notes_for_tomorrow].freeze
  # The word for each self-grade, 1–5: shown on the grade tiles' tooltips, in the check-in summary
  # and sent to the assistant so it can name the grade.
  RATING_WORDS = %w[Rough Shaky Okay Good Great].freeze

  belongs_to :tomorrow_focus_course, class_name: "Course", optional: true
  belongs_to :tomorrow_focus_commitment, class_name: "Commitment", optional: true

  def self.rating_word(rating) = (RATING_WORDS[rating - 1] if rating.is_a?(Integer) && rating.between?(1, 5))

  normalizes :my_words, :notes_for_tomorrow, :agent_summary_md, with: ->(value) { value.strip.presence }
  normalizes :plan_review, :tomorrow_load, with: ->(value) { value.presence }
  normalizes :obstacles, with: ->(value) { Array(value).compact_blank.map(&:to_s).uniq }

  validates :study_date, presence: true, uniqueness: true
  validates :my_rating, numericality: { only_integer: true, in: 1..5 }, allow_nil: true
  validates :plan_review, inclusion: { in: PLAN_REVIEWS }, allow_nil: true
  validates :tomorrow_load, inclusion: { in: LOADS }, allow_nil: true
  validates :my_words, :notes_for_tomorrow, length: { maximum: 4000 }
  validates :agent_summary_md, length: { maximum: 4000 }
  validates :created_by, presence: true
  validate :known_obstacles, :valid_focus

  def self.for_date(date) = find_by(study_date: date)

  def reviewed? = agent_summary_md.present?

  # The first line of the assistant's summary, used as the one-line verdict on Today.
  def verdict
    line = agent_summary_md&.lines&.map { |text| text.gsub(/\A[#>*\-\s]+|[*_`]/, "").strip }&.find(&:present?)
    line&.split(/(?<=[.!?])\s+/)&.first&.truncate(160, separator: " ")
  end

  def plan_review_label = plan_review&.humanize
  def rating_word = self.class.rating_word(my_rating)
  def obstacle_labels = obstacles.filter_map { |key| OBSTACLES[key] }

  def tomorrow_focus
    if tomorrow_focus_commitment_id then "commitment:#{tomorrow_focus_commitment_id}"
    elsif tomorrow_focus_course_id then "course:#{tomorrow_focus_course_id}"
    end
  end

  def tomorrow_focus=(value)
    kind, id = value.to_s.split(":", 2)
    id = Integer(id.to_s, exception: false)
    @invalid_focus = value.present? && !(kind.in?(%w[course commitment]) && id)
    self.tomorrow_focus_course_id = (id if kind == "course")
    self.tomorrow_focus_commitment_id = (id if kind == "commitment")
  end

  # The course "What matters most" points at, directly or through its deadline.
  def focus_course_id = tomorrow_focus_course_id || tomorrow_focus_commitment&.course_id

  def tomorrow_focus_label
    if tomorrow_focus_commitment then tomorrow_focus_commitment.title
    elsif tomorrow_focus_course then tomorrow_focus_course.name
    end
  end

  # Deadlines "What matters most" can name: open and not yet past due (Today asks about those).
  def self.focus_deadlines(study_day, date:, now: Time.current)
    Commitment.where(course: Course.active, due_on: ..date + 14).upcoming.includes(:course)
      .reject { |commitment| commitment.overdue?(study_day, now:) }
  end

  private
    def upcoming_deadline?(id)
      study_day = StudyDay.new(User.sole)
      self.class.focus_deadlines(study_day, date: study_date || study_day.date_at).any? { |commitment| commitment.id == id }
    end

    def known_obstacles
      errors.add(:obstacles, "include an unknown choice") unless (obstacles - OBSTACLES.keys).empty?
    end

    def valid_focus
      errors.add(:tomorrow_focus, "is not a course or deadline") if @invalid_focus
      if tomorrow_focus_course_id_changed? && tomorrow_focus_course_id && !Course.active.exists?(tomorrow_focus_course_id)
        errors.add(:tomorrow_focus, "must be an active course")
      end
      if tomorrow_focus_commitment_id_changed? && tomorrow_focus_commitment_id && !upcoming_deadline?(tomorrow_focus_commitment_id)
        errors.add(:tomorrow_focus, "must be an upcoming deadline")
      end
    end
end
