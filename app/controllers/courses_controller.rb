class CoursesController < ApplicationController
  layout "app", only: :show

  def index
    @courses = Course.active.order(:name).to_a
    render layout: "app"
  end

  def show
    @course = Course.find(params[:id])
    @palette = CoursePalette.new
    @intake_event = Event.course_intakes.where(entity_id: @course.id).where.missing(:reversal).order(id: :desc).first
    @study_day = StudyDay.new(Current.user)
    @today = @study_day.date_at
    @lists = @course.lists.active.order(:position, :id).to_a

    items = Item.where(list_id: @lists.map(&:id), archived_at: nil).includes(:commitment).order(:position, :id).to_a
    items_by_list = items.group_by(&:list_id)
    @facts = @lists.index_with do |list|
      ListFacts.new(list: list, today: @today, items: items_by_list.fetch(list.id, []))
    end

    @commitments = @course.commitments.includes(evidence_links: [ :item, :submission ]).by_cutoff(@study_day)
  end
end
