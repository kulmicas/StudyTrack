require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module StudyTrack
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Don't generate system test files.
    config.generators.system_tests = nil

    # StudyTrack is reached over HTTPS through `tailscale serve`, or over plain HTTP on localhost.
    # Follow the protocol the proxy reports: HTTPS responses get secure cookies and HSTS, and
    # localhost keeps working. A session cookie that is always secure would be dropped on localhost.
    config.force_ssl = true
    config.ssl_options = { redirect: { exclude: ->(request) { !request.ssl? } } }
    config.session_store :cookie_store, key: "_study_track_session", secure: nil

    # There is no login, so a website open in the owner's browser must not reach StudyTrack by
    # pointing its own domain at this machine (DNS rebinding). Answer only to private addresses.
    config.hosts += [ "localhost", /[a-z0-9.-]+\.ts\.net/i, IPAddr.new("0.0.0.0/0"), IPAddr.new("::/0") ]
    config.hosts += ENV.fetch("STUDYTRACK_HOSTS", "").split(",").map(&:strip).compact_blank
  end
end
