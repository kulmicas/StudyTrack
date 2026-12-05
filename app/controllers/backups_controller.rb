class BackupsController < ApplicationController
  include ActionController::Live

  def show
    Dir.mktmpdir("studytrack-backup") do |directory|
      snapshot = File.join(directory, "studytrack.sqlite3")
      ApplicationRecord.with_connection do |connection|
        connection.execute("VACUUM INTO #{connection.quote(snapshot)}")
      end

      response.headers["Cache-Control"] = "no-store"
      response.headers["Last-Modified"] = Time.now.httpdate
      send_stream(filename: "studytrack-#{Date.current.iso8601}.sqlite3", type: "application/vnd.sqlite3") do |stream|
        File.open(snapshot, "rb") do |file|
          while (chunk = file.read(64.kilobytes))
            stream.write(chunk)
          end
        end
      end
    end
  end
end
