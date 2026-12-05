require "pdf-reader"

class SyllabusTextExtractor
  MAX_BYTES = 10.megabytes
  MAX_TEXT_LENGTH = Agent::CourseIntake::MAX_TEXT_LENGTH
  MAX_PAGES = 60
  TEXT_EXTENSIONS = %w[.txt .md .markdown .csv].freeze

  Result = Data.define(:text, :filename, :pages, :truncated, :error) do
    def ok?
      error.nil? && text.present?
    end
  end

  def extract(upload)
    return fail_with("Choose a PDF or text file first.") unless upload.respond_to?(:read)

    filename = File.basename(upload.respond_to?(:original_filename) ? upload.original_filename.to_s : "file")
    return fail_with("File is too large (maximum 10 MB).", filename:) if upload.respond_to?(:size) && upload.size.to_i > MAX_BYTES

    raw = upload.read(MAX_BYTES + 1)
    return fail_with("#{filename} is empty.", filename:) if raw.nil? || raw.empty?
    return fail_with("File is too large (maximum 10 MB).", filename:) if raw.bytesize > MAX_BYTES

    if pdf_file?(filename, upload, raw)
      extract_pdf(raw, filename)
    elsif text_file?(filename, upload)
      extract_text(raw, filename)
    else
      fail_with("Unsupported file type. Upload a PDF, Markdown, CSV, or plain text file.", filename:)
    end
  end

  private
    def pdf_file?(filename, upload, raw)
      File.extname(filename).downcase == ".pdf" ||
        (upload.respond_to?(:content_type) && upload.content_type.to_s.include?("pdf")) ||
        raw.b.start_with?("%PDF-")
    end

    def text_file?(filename, upload)
      TEXT_EXTENSIONS.include?(File.extname(filename).downcase) ||
        (upload.respond_to?(:content_type) && upload.content_type.to_s.start_with?("text/"))
    end

    def extract_pdf(raw, filename)
      return fail_with("#{filename} does not appear to be a valid PDF.", filename:) unless raw.b.start_with?("%PDF-")

      reader = PDF::Reader.new(StringIO.new(raw))
      total_pages = reader.page_count
      chunks = []
      reader.pages.first(MAX_PAGES).each do |page|
        text = page.text.to_s.strip
        chunks << text unless text.empty?
        break if chunks.sum(&:length) > MAX_TEXT_LENGTH + 2_000
      end

      cleaned = normalize_text(chunks.join("\n\n"))
      if cleaned.empty?
        return fail_with("#{filename} has no selectable text (it may be a scanned image). Copy the text or use a text-based PDF.", filename:)
      end

      truncated = cleaned.length > MAX_TEXT_LENGTH || total_pages > MAX_PAGES
      Result.new(text: cleaned.slice(0, MAX_TEXT_LENGTH), filename:, pages: total_pages, truncated:, error: nil)
    rescue PDF::Reader::EncryptedPDFError
      fail_with("#{filename} is password-protected and cannot be read.", filename:)
    rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError
      fail_with("Could not read #{filename}. Try exporting it again or pasting the text.", filename:)
    end

    def extract_text(raw, filename)
      decoded = raw.dup.force_encoding(Encoding::UTF_8)
      decoded = decoded.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "") unless decoded.valid_encoding?
      cleaned = normalize_text(decoded)
      return fail_with("#{filename} is empty.", filename:) if cleaned.empty?

      truncated = cleaned.length > MAX_TEXT_LENGTH
      Result.new(text: cleaned.slice(0, MAX_TEXT_LENGTH), filename:, pages: nil, truncated:, error: nil)
    end

    def normalize_text(text)
      text.gsub("\r\n", "\n")
        .gsub("\r", "\n")
        .lines.map(&:rstrip).join("\n")
        .gsub(/\n{3,}/, "\n\n")
        .strip
    end

    def fail_with(error, filename: nil)
      Result.new(text: nil, filename:, pages: nil, truncated: false, error:)
    end
end
