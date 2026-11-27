class ConversationTag < ApplicationRecord
  MAX_NAME_LENGTH = 64

  belongs_to :workspace

  def self.name_attributes(value)
    return unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")

    name = value.unicode_normalize(:nfc).gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
    return unless name.present? && name.length <= MAX_NAME_LENGTH && !name.match?(/[[:cntrl:]]/)

    { name: name, normalized_name: name.downcase }
  end

  def as_tag_json
    { id: id, name: name, archived: archived_at.present? }
  end
end
