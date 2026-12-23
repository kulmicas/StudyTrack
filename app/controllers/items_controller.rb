class ItemsController < ApplicationController
  def destroy
    item = Item.find(params[:id])
    Ops::ArchiveItem.call(actor: "owner", item_id: item.id)
    broadcast_today
    redirect_to edit_list_path(item.list_id), notice: "Item removed.", status: :see_other
  rescue Ops::Command::Rejected => error
    redirect_to course_path(item.list.course_id), alert: error.message, status: :see_other
  end
end
