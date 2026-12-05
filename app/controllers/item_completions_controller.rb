class ItemCompletionsController < ApplicationController
  def update
    item = Item.find(params[:item_id])
    Ops::MarkItems.call(actor: "owner", item_id: item.id, done: params[:done],
      today: StudyDay.new(Current.user).date_at)
    broadcast_today
    redirect_back fallback_location: course_path(item.list.course_id), status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    redirect_back fallback_location: courses_path, alert: error.message, status: :see_other
  end
end
