require "test_helper"

class ChatMarkdownHelperTest < ActionView::TestCase
  include ChatMarkdownHelper

  test "renders the minimal subset" do
    html = chat_markdown("**6/10** — honest *day*, `7.3` done.\nNext line\n\n**What I changed:**\n- Marked **7.3** done\n- Planned 7.4\n\n1. First\n2. Second")
    assert_equal "<p><strong>6/10</strong> — honest <em>day</em>, <code>7.3</code> done.<br>Next line</p>" \
      "<p><strong>What I changed:</strong></p><ul><li>Marked <strong>7.3</strong> done</li><li>Planned 7.4</li></ul>" \
      "<ol><li>First</li><li>Second</li></ol>", html
  end

  test "a list directly after a line starts its own block" do
    assert_equal "<p>Tomorrow:</p><ul><li>Math 45 min</li></ul><p>Sleep well.</p>",
      chat_markdown("Tomorrow:\n- Math 45 min\nSleep well.")
  end

  test "raw HTML is escaped and never rendered" do
    html = chat_markdown(%(<b>bold</b> <script>alert(1)</script> <img src=x onerror=alert(1)> **ok**))
    assert_includes html, "&lt;b&gt;bold&lt;/b&gt;"
    assert_includes html, "&lt;script&gt;"
    assert_includes html, "<strong>ok</strong>"
    assert_no_match(/<(?:b|script|img)\b/, html)
  end

  test "links allow only http(s) and mailto and open safely" do
    html = chat_markdown("See [the syllabus](https://example.edu/a_b_c?x=1&y=2) and [bad](javascript:alert(1)).")
    assert_includes html, %(<a href="https://example.edu/a_b_c?x=1&amp;y=2" rel="noopener noreferrer nofollow" target="_blank">the syllabus</a>)
    assert_includes html, "and bad)."
    assert_no_match(/javascript/, html)
  end

  test "markers inside code and words are left alone" do
    assert_equal "<p><code>**not bold**</code> snake_case_name 2*3*4</p>", chat_markdown("`**not bold**` snake_case_name 2*3*4")
  end

  test "blank input renders nothing" do
    assert_equal "", chat_markdown(nil)
    assert_equal "", chat_markdown("  \n ")
  end
end
