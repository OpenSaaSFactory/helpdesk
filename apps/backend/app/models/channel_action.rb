class ChannelAction < ApplicationRecord
  belongs_to :workspace
  belongs_to :initiator, class_name: "User"

  def delivery_status
    status == "dispatching" && created_at < 30.seconds.ago ? "unknown" : status
  end
end
