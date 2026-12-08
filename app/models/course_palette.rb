# Maps active courses to the eight tokenised palette slots of the new UI (bg-course-N, -soft, -ink).
# A course stores the owner's chosen hex colour; each active course gets the nearest free slot to
# that colour (by id order), so colours stay close to the owner's choice and never repeat until
# more than eight courses exist. The hex values mirror the theme tokens in
# app/assets/tailwind/application.css. The views render the token classes; the API reports the hex.
class CoursePalette
  SLOTS = { 1 => "#e85d6a", 2 => "#19a7ce", 3 => "#4664d9", 4 => "#f4c95d",
            5 => "#8b6fd8", 6 => "#2fb37f", 7 => "#f2884b", 8 => "#d864a9" }.freeze

  Entry = Data.define(:id, :color)

  # Pass the active courses (or Entry rows); archived courses get a stable id-based slot.
  def initialize(courses = Course.active.order(:id).select(:id, :color))
    @slots = {}
    taken = []
    courses.sort_by(&:id).each do |course|
      free = SLOTS.keys - taken
      free = SLOTS.keys if free.empty?
      slot = free.min_by { |candidate| distance(course.color, SLOTS.fetch(candidate)) }
      taken << slot
      @slots[course.id] = slot
    end
  end

  # Next unused palette hex color for a newly created course (wraps when more than eight exist).
  def self.next_color(courses = Course.active.order(:id).select(:id, :color))
    palette = new(courses)
    taken = courses.map { |course| palette.slot(course) }
    slot = (SLOTS.keys - taken).first || SLOTS.keys[courses.size % SLOTS.size]
    SLOTS.fetch(slot)
  end

  # Accepts a course or a course id.
  def slot(course)
    id = course.respond_to?(:id) ? course.id : course
    @slots.fetch(id) { 1 + (id.to_i % SLOTS.size) }
  end

  # The slot's fill colour as hex: the colour Today shows for the course (for API clients).
  def color(course) = SLOTS.fetch(slot(course))
  def fill(course) = "bg-course-#{slot(course)}"
  def soft(course) = "bg-course-#{slot(course)}-soft"
  def ink(course) = "text-course-#{slot(course)}-ink"
  # For SVG strokes (the ring).
  def stroke(course) = "stroke-course-#{slot(course)}"

  private
    def distance(hex_a, hex_b)
      rgb(hex_a).zip(rgb(hex_b)).sum { |a, b| (a - b)**2 }
    end

    def rgb(hex)
      hex.to_s.delete("#").scan(/../).map { |pair| pair.to_i(16) }.then { |parts| parts.size == 3 ? parts : [ 0, 0, 0 ] }
    end
end
