require "tempfile"

class AttachmentFileFormat
  Invalid = Class.new(StandardError)
  EXTENSIONS = {
    "image/jpeg" => %w[.jpg .jpeg], "image/png" => %w[.png], "image/webp" => %w[.webp],
    "application/pdf" => %w[.pdf]
  }.freeze
  MAX_PIXELS = 32_000_000
  MAX_DIMENSION = 12_000

  def self.identify!(io, filename)
    header = io.read(16).to_s.b
    io.rewind
    type = case header
    when /\A\xFF\xD8\xFF/n then "image/jpeg"
    when /\A\x89PNG\r\n\x1A\n/n then "image/png"
    when /\ARIFF....WEBP/mn then "image/webp"
    when /\A%PDF-\d\.\d/n then "application/pdf"
    end

    unless type && EXTENSIONS.fetch(type).include?(File.extname(filename).downcase)
      raise Invalid, "JPEG, PNG, WebP 이미지 또는 PDF 파일을 선택해 주세요."
    end
    type
  end

  def self.verify!(directory, type)
    original = directory.join("original").to_s
    if type == "application/pdf"
      run!("qpdf", "--check", original)
      return
    end

    width, height = %w[width height].map do |field|
      Tempfile.create("image-dimension") do |output|
        run!("vipsheader", "-f", field, original, output:)
        output.rewind
        Integer(output.read(40).strip, exception: false)
      end
    end
    unless width&.between?(1, MAX_DIMENSION) && height&.between?(1, MAX_DIMENSION) && width * height <= MAX_PIXELS
      raise Invalid, "이미지의 해상도가 허용 범위를 초과했습니다."
    end

    source = "#{original}[fail-on=warning]"
    preview = "#{directory.join('preview.jpg')}[strip,Q=82]"
    run!("vips", "avg", source)
    run!("vips", "thumbnail", source, preview, "960", "--height", "960", "--size", "down")
  end

  def self.run!(*command, output: File::NULL)
    pid = Process.spawn({ "VIPS_CONCURRENCY" => "1" }, "timeout", "--kill-after=1s", "12s", *command,
      out: output, err: File::NULL, rlimit_cpu: 8, rlimit_as: 768.megabytes, rlimit_fsize: 12.megabytes)
    _pid, status = Process.wait2(pid)
    raise Invalid, "파일이 손상되었거나 검사 한도를 초과했습니다." unless status.success?
  end
  private_class_method :run!
end
