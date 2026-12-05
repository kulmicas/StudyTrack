require "test_helper"

class SyllabusTextExtractorTest < ActiveSupport::TestCase
  test "extracts text from a real PDF upload" do
    pdf = build_minimal_pdf("Linear Algebra - Midterm May 18")
    upload = uploaded_file(pdf, "syllabus.pdf", "application/pdf")

    result = SyllabusTextExtractor.new.extract(upload)

    assert result.ok?, "Expected PDF extraction to succeed, got error: #{result.error}"
    assert_equal 1, result.pages
    assert_not result.truncated
    assert_includes result.text, "Linear Algebra - Midterm May 18"
  end

  test "returns a clear message when a PDF has no selectable text" do
    pdf = build_minimal_pdf("")
    upload = uploaded_file(pdf, "scanned.pdf", "application/pdf")

    result = SyllabusTextExtractor.new.extract(upload)

    assert_not result.ok?
    assert_match(/no selectable text/i, result.error)
  end

  test "rejects malformed PDF files cleanly" do
    upload = uploaded_file("not a real pdf file", "broken.pdf", "application/pdf")

    result = SyllabusTextExtractor.new.extract(upload)

    assert_not result.ok?
    assert_match(/valid PDF/i, result.error)
  end

  test "extracts and trims plain text and markdown files" do
    long_text = "Week 1 reading\n" * 2000
    upload = uploaded_file(long_text, "notes.md", "text/markdown")

    result = SyllabusTextExtractor.new.extract(upload)

    assert result.ok?
    assert result.truncated
    assert_equal SyllabusTextExtractor::MAX_TEXT_LENGTH, result.text.length
  end

  test "rejects unsupported file extensions" do
    upload = uploaded_file("binary", "photo.png", "image/png")

    result = SyllabusTextExtractor.new.extract(upload)

    assert_not result.ok?
    assert_match(/Unsupported file type/i, result.error)
  end

  private
    def uploaded_file(content, filename, content_type)
      io = StringIO.new(content)
      io.define_singleton_method(:original_filename) { filename }
      io.define_singleton_method(:content_type) { content_type }
      io
    end

    def build_minimal_pdf(text)
      escaped = text.gsub("\\", "\\\\").gsub("(", "\\(").gsub(")", "\\)")
      stream = text.empty? ? "" : "BT /F1 12 Tf 72 720 Td (#{escaped}) Tj ET"
      objects = [
        "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
        "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n",
        "4 0 obj\n<< /Length #{stream.bytesize} >>\nstream\n#{stream}\nendstream\nendobj\n",
        "5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"
      ]
      pdf = +"%PDF-1.4\n"
      offsets = [ 0 ]
      objects.each do |obj|
        offsets << pdf.bytesize
        pdf << obj
      end
      xref_offset = pdf.bytesize
      pdf << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
      offsets[1..].each { |offset| pdf << format("%010d 00000 n \n", offset) }
      pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref_offset}\n%%EOF\n"
      pdf
    end
end
