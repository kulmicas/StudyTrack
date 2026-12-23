module CheckInHelper
  # Unsent answers stay in the browser tab. A draft belongs to one study day and one saved version of it.
  def check_in_draft_data(page)
    { controller: "check-in", check_in_draft_value: "check-in-#{page.date.iso8601}-#{page.check_in&.updated_at.to_i}",
      action: "input->check-in#changed turbo:submit-end->check-in#submitted turbo:before-stream-render@document->check-in#hold" }
  end
end
