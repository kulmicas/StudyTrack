class BackupFile
  class Invalid < StandardError; end

  HEADER = "SQLite format 3\u0000".b
  MAX_BYTES = 512.megabytes
  SQL_TOKEN = %r{ /\*.*?\*/ | --[^\n]* | '(?:''|[^'])*' | "(?:""|[^"])*" | \w+ | \S }mx

  def self.check_upload!(path)
    raise Invalid, "Choose a backup file to restore." if path.empty?
    raise Invalid, "That file is not a StudyTrack backup." unless File.file?(path)
    raise Invalid, "That backup is empty." if File.zero?(path)
    raise Invalid, "That backup is larger than 512 MB." if File.size(path) > MAX_BYTES
    raise Invalid, "That file is not a SQLite database." unless File.binread(path, HEADER.bytesize) == HEADER
  end

  def self.validate!(database, against:)
    unless database.execute("PRAGMA integrity_check") == [ [ "ok" ] ]
      raise Invalid, "That backup is damaged and cannot be restored."
    end

    schema = self.schema(database)
    unless schema.any? { |type, name, _| type == "table" && name == "schema_migrations" }
      raise Invalid, "That file is not a StudyTrack backup."
    end

    release_versions = ApplicationRecord.connection_pool.migration_context.migrations.map { |migration| migration.version.to_s }.sort
    if versions(database) != versions(against) || versions(database) != release_versions
      raise Invalid, "That backup is from a different version of StudyTrack. Use a backup made with this version."
    end

    unless schema == self.schema(against)
      raise Invalid, "That backup's database schema doesn't match this version of StudyTrack."
    end

    unless database.execute("PRAGMA foreign_key_check").empty?
      raise Invalid, "That backup contains records with missing references."
    end

    validate_owner!(database)
  rescue SQLite3::Exception
    raise Invalid, "That file is not a readable SQLite database."
  end

  def self.schema(database)
    # Compare the definitions as well as the names, including CHECK constraints,
    # foreign keys, partial indexes, and all Solid adapter tables.
    definitions = rows(database, <<~SQL)
      SELECT type, name, sql FROM sqlite_schema
      WHERE name NOT GLOB 'sqlite_*' ORDER BY type, name
    SQL
    definitions.map do |type, name, sql|
      tokens = sql.to_s.scan(SQL_TOKEN).reject { |token| token.start_with?("/*", "--") }
      [ type, name, type == "table" ? table_definition(tokens) : tokens ]
    end
  end

  def self.table_definition(tokens)
    return tokens unless tokens.first(2) == %w[CREATE TABLE] && tokens[3] == "(" && tokens.last == ")"

    # Rails can emit table constraints in a different order when loading schema.rb.
    # Keep column order and compare table-level constraints independently of order.
    depth = 0
    clauses = [ [] ]
    tokens[4...-1].each do |token|
      if token == "," && depth.zero?
        clauses << []
      else
        clauses.last << token
        depth += 1 if token == "("
        depth -= 1 if token == ")"
      end
    end
    constraints, columns = clauses.partition { |clause| clause.first == "CONSTRAINT" }
    [ tokens.first(3), columns, constraints.sort ]
  end

  def self.versions(database)
    rows(database, "SELECT version FROM schema_migrations ORDER BY version").flatten
  end

  def self.rows(database, sql)
    database.execute(sql).map { |row| row.is_a?(Hash) ? row.values : row }
  end

  def self.validate_owner!(database)
    owners = database.execute("SELECT id, ai_provider, ai_model, ai_api_key, ai_replan_model, ai_setup_model FROM users")
    unless owners.one? && owners.first[0] == 1
      raise Invalid, "That backup needs an owner account."
    end

    # User's AI attributes use the default nondeterministic Rails encryption
    # scheme. Decrypt directly so startup never opens the live Rails connection.
    owners.first.drop(1).compact.each do |ciphertext|
      ActiveRecord::Encryption.encryptor.decrypt(ciphertext)
    end
  rescue ActiveRecord::Encryption::Errors::Base
    raise Invalid, "That backup's AI settings could not be decrypted. Use the original SECRET_KEY_BASE to restore it."
  end

  private_class_method :schema, :table_definition, :versions, :rows, :validate_owner!
end
