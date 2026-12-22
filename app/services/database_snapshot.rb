# A complete, consistent copy of the live database, written so that a crash never leaves half a file.
class DatabaseSnapshot
  def self.save!(destination)
    directory = destination.dirname
    temporary = directory.join(".snapshot-#{SecureRandom.hex(8)}.sqlite3")
    ApplicationRecord.with_connection do |connection|
      connection.execute("VACUUM INTO #{connection.quote(temporary.to_s)}")
    end
    File.chmod(0o600, temporary)
    temporary.open("rb", &:fsync)
    File.rename(temporary, destination)
    directory.open("rb", &:fsync)
    destination
  ensure
    temporary&.delete if temporary&.exist?
  end
end
