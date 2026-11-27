require "tempfile"

class AttachmentUploadBodyLimit
  PATH = %r{\A/api/v1/attachments/uploads(?:\.[^/]+)?/?\z}
  MAX_BYTES = 11 * 1024 * 1024
  CHUNK_BYTES = 128 * 1024

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless env["REQUEST_METHOD"] == "POST" && PATH.match?(Rack::Utils.unescape_path(env.fetch("PATH_INFO")))
    return too_large if env["CONTENT_LENGTH"].to_i > MAX_BYTES

    Tempfile.create("helpdesk-upload-request", binmode: true) do |limited|
      input = env.fetch("rack.input")
      copied = 0
      while (chunk = input.read(CHUNK_BYTES)) && !chunk.empty?
        copied += chunk.bytesize
        return too_large if copied > MAX_BYTES

        limited.write(chunk)
      end
      limited.rewind
      @app.call(env.merge("rack.input" => limited, "CONTENT_LENGTH" => copied.to_s))
    end
  end

  private

  def too_large
    [413, { "content-type" => "application/json", "cache-control" => "no-store" },
      ['{"error":{"code":"upload_too_large","message":"The upload exceeds the request limit."}}']]
  end
end
