class CustomerEmailRateLimit < ApplicationRecord
  Limited = Class.new(StandardError)
  WINDOW = 10.minutes

  def self.consume!(inbox_id:, email:, subject:, ip:)
    window_start = Time.at(Time.current.to_i.div(WINDOW.to_i) * WINDOW.to_i).utc
    limits = {
      ["inbox", inbox_id] => 60,
      ["address", inbox_id, CustomerReplyPreference.email_digest(email)] => 5,
      ["subject", inbox_id, subject] => 5,
      ["ip", ip] => 20
    }.to_h do |parts, maximum|
      [CustomerReplySecrets.digest(parts.to_json, purpose: "rate-limit"), maximum]
    end

    where("window_start < ?", window_start - 1.hour).delete_all
    transaction(requires_new: true) do
      insert_all(limits.keys.sort.map { |key| { key_digest: key, window_start: window_start } },
        unique_by: :index_customer_email_rate_limits_key)
      buckets = where(key_digest: limits.keys, window_start: window_start).order(:key_digest).lock.to_a
      raise Limited if buckets.any? { |bucket| bucket.count >= limits.fetch(bucket.key_digest) }

      where(id: buckets.map(&:id)).update_all("count = count + 1")
    end
  end
end
