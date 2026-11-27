module Api
  module V1
    class IdentitySourcesController < BaseController
      def index
        render json: { identity_sources: sources.order(:name, :id).map { |source| source_json(source) } }
      end

      def create
        scope = sources
        require_persistent_key
        name = json_field("name")
        unless name.is_a?(String) && name.valid_encoding? && !name.include?("\0") && name.strip.present? && name.strip.length <= 120
          raise InvalidRequest, "Enter an identity source name of up to 120 characters."
        end

        key = IdentitySigningKey.generate
        source = scope.create!(name: name.strip, signing_key_ciphertext: IdentitySigningKey.encrypt(key))
        render json: { identity_source: source_json(source), signing_key: key }, status: :created
      end

      def rotate
        source = sources.find(path_id!(:source_id))
        require_persistent_key
        key = IdentitySigningKey.generate
        source.with_lock do
          source.update!(signing_key_ciphertext: IdentitySigningKey.encrypt(key), key_version: source.key_version + 1)
          VisitorSession.where(workspace_id: source.workspace_id, contact_id: Contact.where(identity_source_id: source.id).select(:id),
            revoked_at: nil).update_all(revoked_at: Time.current)
        end
        render json: { identity_source: source_json(source), signing_key: key }
      end

      private

      def require_persistent_key
        return if IdentitySigningKey.configured?

        raise InvalidRequest, "Configure a persistent SECRET_KEY_BASE before issuing identity signing keys."
      end

      def sources
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        membership = Membership.find_by!(workspace_id: path_id!(:workspace_id), user_id: session.user_id, role: :admin)
        IdentitySource.where(workspace_id: membership.workspace_id)
      end

      def source_json(source)
        { id: source.id, name: source.name }
      end
    end
  end
end
