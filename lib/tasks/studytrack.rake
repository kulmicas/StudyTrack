namespace :studytrack do
  desc "Apply a staged restore with the server stopped, then prepare the database"
  task prepare: :environment do
    StudytrackDatabaseLock.with_lock do
      ActiveRecord::Base.connection_handler.clear_all_connections!
      DatabaseRestore.new.apply!
      Rake::Task["db:prepare"].invoke
    end
  end

  # Run by DatabaseRestore with DATABASE_URL pointing at a copy of the backup. Unlike db:migrate it
  # never writes db/schema.rb.
  desc "Update a copy of an older backup to this version"
  task migrate_backup: :environment do
    abort "Set DATABASE_URL to the backup copy." if ENV["DATABASE_URL"].blank?

    ActiveRecord::Base.connection_pool.migration_context.migrate
  end
end
