# One copy of the database a day, kept beside it in the storage volume. It covers mistakes and a
# damaged database, not a lost machine: the owner's own downloads do that.
class AutomaticBackups
  KEEP = 14
  Backup = Data.define(:date, :path)

  def initialize(database: ApplicationRecord.connection_db_config.database)
    database = Rails.root.join(database).expand_path
    named = %w[production.sqlite3 development.sqlite3].include?(database.basename.to_s)
    @directory = database.dirname.join(named ? "backups" : "#{database.basename}.backups")
  end

  # Newest first.
  def all
    @directory.glob("studytrack-*.sqlite3").filter_map { |path|
      date = path.basename.to_s[/\Astudytrack-(\d{4}-\d{2}-\d{2})\.sqlite3\z/, 1]
      Backup.new(date: Date.iso8601(date), path:) if date
    }.sort_by(&:date).reverse
  end

  # Saves today's copy unless it exists. Nothing is removed until the new copy is in place.
  def save_today!
    return unless (owner = User.first)

    date = StudyDay.new(owner).date_at
    return if all.any? { |backup| backup.date == date }

    FileUtils.mkdir_p(@directory, mode: 0o700)
    DatabaseSnapshot.save!(@directory.join("studytrack-#{date.iso8601}.sqlite3"))
    all.drop(KEEP).each { |backup| backup.path.delete }
  end
end
