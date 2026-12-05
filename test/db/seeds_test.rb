require "test_helper"

class SeedsTest < ActiveSupport::TestCase
  SEED_FILE = Rails.root.join("db/seeds.rb")

  test "seeding without DEMO creates no owner" do
    with_env("DEMO" => nil) do
      assert_no_difference "User.count" do
        capture_io { load SEED_FILE }
      end
    end
  end

  test "demo seeding creates the owner and courses" do
    with_env("DEMO" => "1") do
      assert_difference({ "User.count" => 1, "Course.count" => 4 }) do
        capture_io { load SEED_FILE }
      end

      assert_equal "Europe/Helsinki", User.sole.timezone
    end
  end

  private
    def with_env(values)
      previous = values.to_h { |key, _value| [ key, ENV[key] ] }
      values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
      yield
    ensure
      previous.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    end
end
