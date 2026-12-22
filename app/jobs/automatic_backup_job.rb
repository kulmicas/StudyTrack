class AutomaticBackupJob < ApplicationJob
  def perform
    AutomaticBackups.new.save_today!
  end
end
