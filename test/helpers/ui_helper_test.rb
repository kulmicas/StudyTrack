require "test_helper"

class UiHelperTest < ActionView::TestCase
  test "icons are vendored and unknown names fail loudly" do
    assert_includes icon("play"), 'aria-hidden="true"'
    assert_raises(ArgumentError) { icon("does-not-exist") }
  end
end
