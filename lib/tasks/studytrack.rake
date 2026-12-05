namespace :studytrack do
  desc "Apply a staged restore with the server stopped, then prepare the database"
  task prepare: :environment do
    StudytrackDatabaseLock.with_lock do
      ActiveRecord::Base.connection_handler.clear_all_connections!
      DatabaseRestore.new.apply!
      Rake::Task["db:prepare"].invoke
    end
  end
end
