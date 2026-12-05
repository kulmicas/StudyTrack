# Minimal, safe Markdown for assistant replies: paragraphs, line breaks, bullet and numbered
# lists, **bold**, *italics*, `code` and [links](https://…). Raw HTML is never passed through:
# everything is escaped first, tags are added by us, and the result is sanitized to an allowlist.
module ChatMarkdownHelper
  CHAT_TAGS = %w[p br ul ol li strong em code a].freeze
  CHAT_ATTRIBUTES = %w[href rel target].freeze
  LIST_ITEM = /\A\s*(?:([-*•])|(\d+)[.)])\s+(.*)\z/

  def chat_markdown(source)
    text = source.to_s.gsub("\r\n", "\n").strip
    return "".html_safe if text.empty?

    html = chat_blocks(text.split("\n")).join
    sanitize(html, tags: CHAT_TAGS, attributes: CHAT_ATTRIBUTES)
  end

  private
    # Consecutive list lines become one list; other lines form paragraphs split by blank lines.
    def chat_blocks(lines)
      blocks = []
      paragraph = []
      list = nil
      flush_paragraph = -> {
        blocks << "<p>#{paragraph.map { |line| chat_inline(line) }.join("<br>")}</p>" if paragraph.any?
        paragraph = []
      }
      flush_list = -> {
        if list
          blocks << "<#{list[:tag]}>#{list[:items].map { |item| "<li>#{chat_inline(item)}</li>" }.join}</#{list[:tag]}>"
        end
        list = nil
      }

      lines.each do |line|
        if (match = line.match(LIST_ITEM))
          tag = match[1] ? "ul" : "ol"
          flush_paragraph.call
          flush_list.call if list && list[:tag] != tag
          list ||= { tag:, items: [] }
          list[:items] << match[3]
        elsif line.strip.empty?
          flush_paragraph.call
          flush_list.call
        else
          flush_list.call
          paragraph << line.strip.sub(/\A#+\s+(.*)\z/, '**\1**') # Headings read as bold lines in chat.
        end
      end
      flush_paragraph.call
      flush_list.call
      blocks
    end

    def chat_inline(text)
      slots = []
      slot = ->(html) { slots << html; "\u0000#{slots.size - 1}\u0000" }

      html = ERB::Util.html_escape(text).to_str
      html = html.gsub(/`([^`\n]+)`/) { slot.call("<code>#{Regexp.last_match(1)}</code>") }
      html = html.gsub(/\[([^\]\n]+)\]\(([^)\s]+)\)/) do
        label, href = Regexp.last_match(1), Regexp.last_match(2)
        if CGI.unescapeHTML(href).match?(/\A(?:https?:\/\/|mailto:)/i)
          slot.call(%(<a href="#{href}" rel="noopener noreferrer nofollow" target="_blank">#{chat_emphasis(label)}</a>))
        else
          label
        end
      end
      chat_emphasis(html).gsub(/\u0000(\d+)\u0000/) { slots[Regexp.last_match(1).to_i] }
    end

    def chat_emphasis(html)
      html
        .gsub(/\*\*(?=\S)(.+?)(?<=\S)\*\*/, '<strong>\1</strong>')
        .gsub(/(?<![\w_])__(?=\S)(.+?)(?<=\S)__(?![\w_])/, '<strong>\1</strong>')
        .gsub(/(?<![*\w])\*(?=[^\s*])([^*\n]+?)(?<=[^\s*])\*(?![*\w])/, '<em>\1</em>')
        .gsub(/(?<![\w_])_(?=[^\s_])([^_\n]+?)(?<=[^\s_])_(?![\w_])/, '<em>\1</em>')
    end
end
