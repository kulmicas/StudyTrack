require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"

class DockerEntrypointTest < ActiveSupport::TestCase
  test "database preparation never enables demo seeding" do
    calls = run_entrypoint({ "DEMO" => "1" }, "./bin/rails", "server")

    assert_equal 2, calls.size
    assert_equal "./bin/rails studytrack:prepare DEMO=0", calls.first.fetch("args")
    assert_match(%r{/bin/rails server DEMO=1\z}, calls.last.fetch("args"))
  end

  test "plain docker serves on port 80 and Puma on 3000" do
    call = run_entrypoint({}, "./bin/rails", "server").last

    assert_equal [ "80", "3000" ], call.values_at("http_port", "target_port")
  end

  test "an explicit HTTP_PORT is kept and Puma moves out of its way" do
    call = run_entrypoint({ "HTTP_PORT" => "3000" }, "./bin/rails", "server").last

    assert_equal [ "3000", "3001" ], call.values_at("http_port", "target_port")
  end

  test "an explicit Puma port is preserved when ports differ" do
    call = run_entrypoint({ "TARGET_PORT" => "4000" }, "./bin/rails", "server").last

    assert_equal "4000", call.fetch("target_port")
  end

  test "the server refuses to start without a storage volume" do
    stderr = run_entrypoint({}, "./bin/rails", "server", stubs: { "awk" => "exit 1" }, success: false)

    assert_match(/needs a volume mounted at \/rails\/storage/, stderr)
  end

  test "an explicitly ephemeral container may start without a volume" do
    calls = run_entrypoint({ "STUDYTRACK_EPHEMERAL" => "1" }, "./bin/rails", "server", stubs: { "awk" => "exit 1" })

    assert_equal 2, calls.size
  end

  test "the server refuses to start when storage cannot be written" do
    stderr = run_entrypoint({}, "./bin/rails", "server", stubs: { "mktemp" => "exit 1" }, success: false)

    assert_match(/chown -R 1000:1000/, stderr)
  end

  test "other commands skip the storage checks and preparation" do
    calls = run_entrypoint({}, "./bin/rails", "console", stubs: { "awk" => "exit 1" })

    assert_equal 1, calls.size
    assert_match(%r{/bin/rails console DEMO=\z}, calls.sole.fetch("args"))
  end

  private
    # Runs the real entrypoint against a stub rails binary and returns one hash per call.
    def run_entrypoint(env, *arguments, stubs: {}, success: true)
      Dir.mktmpdir("studytrack-entrypoint") do |directory|
        FileUtils.mkdir_p(File.join(directory, "bin"))
        log = File.join(directory, "calls.log")
        stub = File.join(directory, "bin", "rails")
        File.write(stub, <<~SH)
          #!/bin/bash
          echo "http_port=${HTTP_PORT-}" >> "#{log}"
          echo "target_port=${TARGET_PORT-}" >> "#{log}"
          echo "args=$0 $* DEMO=${DEMO-}" >> "#{log}"
        SH
        FileUtils.chmod(0o755, stub)

        # The storage checks pass unless a test stubs them to fail.
        { "awk" => "exit 0", "mktemp" => "echo #{directory}/probe", "rm" => "exit 0" }.merge(stubs).each do |name, command|
          path = File.join(directory, "bin", name)
          File.write(path, "#!/bin/sh\n#{command}\n")
          FileUtils.chmod(0o755, path)
        end

        environment = {
          "HTTP_PORT" => nil, "TARGET_PORT" => nil, "STUDYTRACK_EPHEMERAL" => nil,
          "PATH" => "#{File.join(directory, "bin")}:#{ENV.fetch("PATH")}"
        }.merge(env)

        _output, error, status = Open3.capture3(
          environment,
          Rails.root.join("bin/docker-entrypoint").to_s, *arguments,
          chdir: directory
        )
        assert_equal success, status.success?, error
        unless success
          assert_not File.exist?(log)
          return error
        end

        File.readlines(log, chomp: true).each_slice(3).map do |port_line, target_line, args_line|
          { "http_port" => port_line.delete_prefix("http_port="), "target_port" => target_line.delete_prefix("target_port="),
            "args" => args_line.delete_prefix("args=") }
        end
      end
    end
end
