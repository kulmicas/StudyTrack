# A plain JSON copy of the owner's records for reading or moving elsewhere. The restorable
# format is the SQLite backup; this export deliberately leaves out the owner, the AI settings
# (which need SECRET_KEY_BASE to decrypt) and the change log.
class DataExport
  TABLES = %w[courses lists items commitments commitment_evidences day_plans allocations progress_marks study_sessions check_ins study_preferences].freeze

  def call
    existing = ApplicationRecord.connection.tables
    tables = TABLES.select { |table| existing.include?(table) }.to_h do |table|
      [ table, rows(table) ]
    end

    tables.merge(
      "app" => "StudyTrack",
      "exported_at" => Time.current.utc.iso8601,
      "schema_version" => ApplicationRecord.connection.select_value("SELECT max(version) FROM schema_migrations")
    )
  end

  private
    # Table names come from the constant above, never from input.
    def rows(table)
      quoted = ApplicationRecord.connection.quote_table_name(table)
      ApplicationRecord.connection.select_all("SELECT * FROM #{quoted} ORDER BY id").to_a
    end
end
