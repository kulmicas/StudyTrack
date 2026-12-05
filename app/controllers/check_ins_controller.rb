# The evening check-in page. The form posts to agent_chats#check_in, which saves the answers and
# starts the assistant's review; the page then shows that conversation.
class CheckInsController < ApplicationController
  include CheckInDate
  layout "app"

  def show
    @page = CheckInPage.new(owner: Current.user, date: requested_check_in_date(params[:study_date]))
    @page.revising = params[:revise].present?
  end
end
