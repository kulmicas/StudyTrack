module CourseworkHelper
  # A deliberately small markdown subset: headings, paragraphs, lists, bold,
  # italics and inline code. Everything is escaped before tags are added.
  def render_markdown(source, heading_offset: 1)
    text = source.to_s
    return "".html_safe if text.blank?

    blocks = text.gsub("\r\n", "\n").split(/\n{2,}/)
    safe_join(blocks.map { |block| markdown_block(block.strip, heading_offset:) })
  end

  def item_schedule(item)
    parts = []
    parts << "due #{item.due_on.strftime('%-d %b')}" if item.due_on
    parts << "planned #{item.planned_on.strftime('%-d %b')}" if item.planned_on
    parts.join(" · ")
  end

  # Small-area label: early work is framed as progress, late work as what is left.
  # Only facts that say something: no "0 done" and no pace. The implicit Loose list is just
  # a place for stray items, so it only mentions due dates and slips.
  def list_fact_parts(list, facts, slipped_class:)
    loose = implicit_loose_list?(list)
    parts = []
    unless loose
      if facts.done_count.positive?
        parts << safe_join([ tag.strong(facts.done_count), " of #{facts.total_count} done" ])
      end
      parts << "need #{format('%.1f', facts.needed_per_day)}/day" if facts.needed_per_day.to_f.positive?
    end
    parts << "next due #{facts.next_due.due_on.strftime('%a %-d %b')}" if facts.next_due
    parts << tag.span(pluralize(facts.slipped.size, "slipped item"), class: slipped_class) if facts.slipped.any?
    parts
  end

  # Every new course gets an implicit "Loose" list for stray items.
  def implicit_loose_list?(list) = list.name == "Loose" && list.position.zero?

  def course_countdown_label(days)
    days.positive? ? "In #{pluralize(days, 'day')}" : countdown_label(days)
  end

  def commitment_outcome_actions(commitment, overdue:)
    actions = [ [ commitment.completion_action, "met" ] ]
    actions << [ "Missed", "missed" ] if overdue
    actions << [ "Drop", "dropped" ]
  end

  private
    def markdown_block(block, heading_offset:)
      lines = block.split("\n").map(&:strip).reject(&:blank?)
      return "".html_safe if lines.empty?

      if lines.first.match?(/\A#+\s/)
        level = [ lines.first[/\A#+/].length + heading_offset, 4 ].min
        title = lines.shift.sub(/\A#+\s*/, "")
        content_tag(:"h#{level}", markdown_inline(title)) + markdown_body(lines)
      else
        markdown_body(lines)
      end
    end

    # A block's body: bullet list, numbered list or a paragraph with line breaks.
    def markdown_body(lines)
      return "".html_safe if lines.empty?

      if lines.all? { |line| line.match?(/\A[-*]\s+/) }
        content_tag(:ul, safe_join(lines.map do |line|
          content_tag(:li, markdown_inline(line.sub(/\A[-*]\s+/, "")))
        end))
      elsif lines.all? { |line| line.match?(/\A\d+\.\s+/) }
        content_tag(:ol, safe_join(lines.map do |line|
          content_tag(:li, markdown_inline(line.sub(/\A\d+\.\s+/, "")))
        end))
      else
        content_tag(:p, safe_join(lines.map { |line| markdown_inline(line) }, tag(:br)))
      end
    end

    def markdown_inline(text)
      escaped = ERB::Util.html_escape(text)
      escaped = escaped.gsub(/`([^`]+)`/, '<code>\1</code>')
      escaped = escaped.gsub(/\*\*([^*]+)\*\*/, '<strong>\1</strong>')
      escaped.gsub(/(?<!\*)\*([^*]+)\*(?!\*)/, '<em>\1</em>').html_safe
    end
end
