# The generic demo is opt-in. Re-running on an existing instance does nothing.
if ENV["DEMO"] == "1"
  if User.exists?
    puts "StudyTrack is already set up; skipping the demo seed."
  else
    require_relative "demo_data"
    ApplicationRecord.transaction { DemoData.load }
    puts "Seeded the demo owner with four courses."
  end
else
  puts "Skipping demo seed. Set DEMO=1 to load demo data."
end
