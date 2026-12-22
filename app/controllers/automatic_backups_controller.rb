class AutomaticBackupsController < ApplicationController
  def show
    backup = AutomaticBackups.new.all.find { |copy| copy.date.iso8601 == params[:id] }
    raise ActiveRecord::RecordNotFound unless backup

    response.headers["Cache-Control"] = "no-store"
    send_file backup.path, filename: backup.path.basename.to_s, type: "application/vnd.sqlite3"
  end
end
