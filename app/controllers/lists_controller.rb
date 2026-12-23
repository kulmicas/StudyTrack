# Adding and correcting coursework by hand: a list, what counts as done, and its items, one per line.
class ListsController < ApplicationController
  layout "app"

  before_action :load_list, only: %i[ edit update destroy ]

  def new
    @course = Course.active.find(params[:course_id])
    @list = @course.lists.new
    load_deadlines
  end

  def create
    @course = Course.active.find(params[:course_id])
    @list = @course.lists.new
    save(:new, "Coursework added.")
  end

  def edit
    load_deadlines
  end

  def update
    save(:edit, "Coursework updated.", list_id: @list.id)
  end

  def destroy
    Ops::ArchiveList.call(actor: "owner", list_id: @list.id)
    broadcast_today
    redirect_to course_path(@course), notice: "#{@list.name} is removed. Finished work stays in your history.", status: :see_other
  end

  private
    def load_list
      @list = List.active.find(params[:id])
      @course = @list.course
    end

    def load_deadlines
      @deadlines = @course.commitments.upcoming.where.not(kind: "gate")
    end

    def save(template, notice, **target)
      form = params.expect(list: %i[ name done_means target_on new_items commitment_id ])
      values = form.slice(:name, :done_means, :target_on).to_h.symbolize_keys
      @new_items = form[:new_items].to_s
      @new_items_for = form[:commitment_id].presence
      list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, items: new_items, merge_items: true, **target, **values)
      broadcast_today
      redirect_to course_path(@course, anchor: helpers.dom_id(list)), notice:, status: :see_other
    rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
      load_deadlines
      @list.assign_attributes(values)
      flash.now.alert = error.message
      render template, status: :unprocessable_entity
    end

    def new_items
      entries = @new_items.lines.map(&:strip).reject(&:empty?).map { |label| { label: } }
      entries.each { |entry| entry[:commitment_id] = @new_items_for } if @new_items_for
      entries.presence
    end
end
